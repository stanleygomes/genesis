# /// script
# requires-python = ">=3.12"
# dependencies = ["rawpy", "numpy", "scipy", "pillow"]
# ///
"""Edita uma pasta de CR3 em lote com os presets Hudson Yards (cor) e Monochrome (P&B).

  prepare PASTA   decodifica, grava as prévias e monta as folhas de contato
  apply PASTA FOLHA RESPOSTA   grava os ajustes que o agente sugeriu pra uma folha
  review PASTA    página local de ajuste fino
  export PASTA    JPEG em resolução cheia

Tudo fica em PASTA/photo-edit/; o CR3 nunca muda. A edição de cada foto é um JSON em
edits/ (ajustes do agente + os manuais); o JPEG é só consequência dele.
"""

import argparse
import io
import json
import random
import subprocess
import sys
import webbrowser
from concurrent.futures import ProcessPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ASSETS = Path(__file__).resolve().parents[1] / "assets"
PRESETS = {
  "cor": ASSETS / "presets" / "hudson-yards.json",
  "pb": ASSETS / "presets" / "monochrome.json",
}
CACHE_EDGE = 1600  # lado maior do cache linear (revisão re-renderiza dele)
PREVIEW_EDGE = CACHE_EDGE  # do tamanho do cache: o zoom da revisão precisa de pixel
SHEET_SIZE = 9  # fotos por folha
SHEET_TILE = 520
SLIDERS = {  # slider do Lightroom: (rótulo, mínimo, máximo, passo)
  "Exposure2012": ("Exposição", -1.5, 1.5, 0.05),
  "Contrast2012": ("Contraste", -50, 50, 1),
  "Highlights2012": ("Altas luzes", -80, 80, 1),
  "Shadows2012": ("Sombras", -80, 80, 1),
  "Whites2012": ("Brancos", -50, 50, 1),
  "Blacks2012": ("Pretos", -50, 50, 1),
  "IncrementalTemperature": ("Temperatura", -40, 40, 1),
  "IncrementalTint": ("Matiz", -40, 40, 1),
  "Vibrance": ("Vibração", -40, 40, 1),
}
VERSIONS = ("cor", "pb")


def motor():
  """O motor (LibRaw, scipy) só carrega quando renderiza: --help e testes rodam sem."""
  import engine

  return engine


# ---------- pasta e edição ----------


def workdir(folder: Path) -> Path:
  return folder / "photo-edit"


def find_raws(folder: Path) -> list[Path]:
  return sorted(p for p in folder.iterdir() if p.suffix.lower() == ".cr3")


def edit_path(folder: Path, stem: str) -> Path:
  return workdir(folder) / "edits" / f"{stem}.json"


def load_edit(folder: Path, stem: str) -> dict | None:
  path = edit_path(folder, stem)
  return json.loads(path.read_text()) if path.exists() else None


def save_edit(folder: Path, edit: dict) -> None:
  path = edit_path(folder, Path(edit["foto"]).stem)
  path.parent.mkdir(parents=True, exist_ok=True)
  tmp = path.with_suffix(".tmp")
  tmp.write_text(json.dumps(edit, ensure_ascii=False, indent=2))
  tmp.replace(path)


def new_edit(raw: Path, ev: float) -> dict:
  return {
    "foto": raw.name,
    "ev": round(ev, 3),
    "ia": None,
    "ajustes": {},
    "versoes": ["cor"],
    "pular": False,
    "girar": 0,
  }


def clamp_sliders(values: dict) -> dict:
  out = {}
  for key, (_, lo, hi, _) in SLIDERS.items():
    try:
      value = float(values.get(key) or 0)
    except (TypeError, ValueError):
      value = 0.0
    if value:
      out[key] = round(min(max(value, lo), hi), 2)
  return out


def deltas(edit: dict) -> dict:
  """IA + ajuste manual somados: os dois são relativos ao preset."""
  ia = (edit.get("ia") or {}).get("ajustes") or {}
  manual = edit.get("ajustes") or {}
  return {k: ia.get(k, 0) + manual.get(k, 0) for k in set(ia) | set(manual)}


def render(lin: np.ndarray, edit: dict, version: str, extra: dict | None = None):
  s, curves = motor().load_preset(PRESETS[version])
  s = motor().with_deltas(s, extra if extra is not None else deltas(edit))
  img = Image.fromarray(motor().render(lin, edit["ev"], s, curves))
  return rotate(img, edit)


def rotate(img: Image.Image, edit: dict) -> Image.Image:
  """Gira no sentido horário (girar = 0, 90, 180 ou 270)."""
  angle = edit.get("girar", 0) % 360
  return img.rotate(-angle, expand=True) if angle else img


def shrink(lin: np.ndarray, edge: int) -> np.ndarray:
  step = max(1, round(max(lin.shape[:2]) / edge))
  return lin[::step, ::step]


# ---------- prepare ----------


def cache_path(folder: Path, stem: str) -> Path:
  return workdir(folder) / "cache" / f"{stem}.npy"


def preview_path(folder: Path, stem: str, version: str) -> Path:
  return workdir(folder) / "previews" / f"{stem}-{version}.jpg"


def write_previews(folder: Path, edit: dict) -> None:
  stem = Path(edit["foto"]).stem
  lin = shrink(np.load(cache_path(folder, stem)).astype(np.float32), PREVIEW_EDGE)
  for version in VERSIONS:
    img = render(lin, edit, version)
    img.thumbnail((PREVIEW_EDGE, PREVIEW_EDGE))
    path = preview_path(folder, stem, version)
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, quality=85)


def write_original(folder: Path, stem: str, camera: Image.Image) -> None:
  """O JPEG da câmera (sem edição) vira o "antes" da revisão."""
  img = camera.copy()
  img.thumbnail((PREVIEW_EDGE, PREVIEW_EDGE))
  img.save(preview_path(folder, stem, "orig"), quality=85)


def taken_at(camera: Image.Image) -> str | None:
  """Data da foto (EXIF DateTimeOriginal, "AAAA:MM:DD HH:MM:SS"): ordena a revisão."""
  exif = camera.getexif()
  return exif.get_ifd(0x8769).get(0x9003) or exif.get(0x0132)


def prepare_one(folder: Path, raw: Path) -> str:
  """Decodifica em meia resolução, acha a exposição e grava cache + prévias."""
  lin, camera = motor().load_raw(raw, half=True)
  ev = motor().match_exposure(lin, camera) if camera else 0.0
  path = cache_path(folder, raw.stem)
  path.parent.mkdir(parents=True, exist_ok=True)
  np.save(path, shrink(lin, CACHE_EDGE).astype(np.float16))
  edit = load_edit(folder, raw.stem) or new_edit(raw, ev)
  edit["ev"] = round(ev, 3)
  save_edit(folder, edit)
  write_previews(folder, edit)
  if camera:
    write_original(folder, raw.stem, camera)
    edit["data"] = taken_at(camera)
    save_edit(folder, edit)
  return f"{raw.name}: ev {ev:+.2f}"


def decode_all(folder: Path, raws: list[Path], workers: int, redo: bool) -> None:
  todo = [r for r in raws if redo or not cache_path(folder, r.stem).exists()]
  print(f"📷 {len(raws)} fotos, {len(todo)} pra decodificar ({workers} por vez)")
  with ProcessPoolExecutor(workers) as pool:
    jobs = [pool.submit(prepare_one, folder, raw) for raw in todo]
    for i, job in enumerate(jobs, 1):
      try:
        print(f"  [{i}/{len(todo)}] {job.result()}")
      except Exception as error:  # noqa: BLE001 - uma foto ruim não para o lote
        print(f"  [{i}/{len(todo)}] ❌ {todo[i - 1].name}: {error}", file=sys.stderr)


# ---------- folhas de contato (o agente olha e sugere) ----------


def contact_sheet(folder: Path, edits: list[dict]) -> Image.Image:
  """Grade 3x3 numerada, com o preset de cor e sem ajuste (o que o agente corrige)."""
  cols = 3
  rows = -(-len(edits) // cols)
  sheet = Image.new("RGB", (cols * SHEET_TILE, rows * SHEET_TILE), "white")
  draw = ImageDraw.Draw(sheet)
  for i, edit in enumerate(edits):
    lin = np.load(cache_path(folder, Path(edit["foto"]).stem)).astype(np.float32)
    tile = render(shrink(lin, SHEET_TILE), edit, "cor", extra={})
    tile.thumbnail((SHEET_TILE - 8, SHEET_TILE - 8))
    x, y = (i % cols) * SHEET_TILE + 4, (i // cols) * SHEET_TILE + 4
    sheet.paste(tile, (x, y))
    draw.rectangle((x, y, x + 44, y + 36), fill="black")
    draw.text((x + 10, y + 6), str(i + 1), fill="white", font_size=26)
  return sheet


def apply_ai(folder: Path, edits: list[dict], answers: list[dict]) -> int:
  """Grava a sugestão de cada foto da folha; devolve quantas ficaram sem resposta."""
  missing = 0
  by_n = {a.get("n"): a for a in answers if isinstance(a, dict)}
  for i, edit in enumerate(edits, 1):
    answer = by_n.get(i)
    if not answer:
      missing += 1
      print(f"  ⚠️ sem resposta pra foto {i} ({edit['foto']})", file=sys.stderr)
      continue
    edit["ia"] = {
      "ajustes": clamp_sliders(answer),
      "sugere_pb": bool(answer.get("sugere_pb")),
      "motivo": str(answer.get("motivo") or "")[:300],
    }
    save_edit(folder, edit)
    write_previews(folder, edit)
    pb = " · P&B?" if edit["ia"]["sugere_pb"] else ""
    print(f"  {edit['foto']}: {edit['ia']['ajustes'] or 'ok'}{pb}")
  return missing


def make_sheets(folder: Path, raws: list[Path], redo: bool) -> list[Path]:
  """Uma folha por grupo de fotos sem sugestão + um JSON que diz qual número é quem."""
  edits = [e for r in raws if (e := load_edit(folder, r.stem))]
  todo = [e for e in edits if redo or not e.get("ia")]
  out = workdir(folder) / "sheets"
  out.mkdir(parents=True, exist_ok=True)
  for old in out.glob("sheet-*"):
    old.unlink()
  sheets = []
  for k, start in enumerate(range(0, len(todo), SHEET_SIZE), 1):
    group = todo[start : start + SHEET_SIZE]
    path = out / f"sheet-{k:02d}.jpg"
    contact_sheet(folder, group).save(path, quality=85)
    stems = [Path(e["foto"]).stem for e in group]
    path.with_suffix(".json").write_text(json.dumps(stems))
    sheets.append(path)
  return sheets


def cmd_apply(args: argparse.Namespace) -> int:
  folder = args.pasta.expanduser().resolve()
  index = workdir(folder) / "sheets" / f"{Path(args.folha).stem}.json"
  if not index.is_file():
    print(f"❌ folha {args.folha} não existe", file=sys.stderr)
    return 2
  text = sys.stdin.read() if args.resposta == "-" else Path(args.resposta).read_text()
  try:
    answers = json.loads(text)
  except ValueError as error:
    print(f"❌ a resposta não é JSON: {error}", file=sys.stderr)
    return 2
  if not isinstance(answers, list):
    print("❌ a resposta tem de ser uma lista, um item por foto", file=sys.stderr)
    return 2
  edits = [
    e for stem in json.loads(index.read_text()) if (e := load_edit(folder, stem))
  ]
  return 3 if apply_ai(folder, edits, answers) else 0


def cmd_prepare(args: argparse.Namespace) -> int:
  folder = args.pasta.expanduser().resolve()
  raws = find_raws(folder)
  if not raws:
    print(f"❌ nenhum CR3 em {folder}", file=sys.stderr)
    return 2
  if args.sample:
    raws = sorted(random.sample(raws, min(args.sample, len(raws))))
    print(f"🎲 amostra: {', '.join(r.stem for r in raws)}")
  decode_all(folder, raws, args.workers, args.redo)
  sheets = make_sheets(folder, raws, args.redo)
  for path in sheets:
    print(f"🗂️ {path}")
  print(f"✅ pronto: {len(sheets)} folha(s) esperando sugestão")
  return 3 if any(not load_edit(folder, r.stem) for r in raws) else 0


# ---------- review (página local) ----------


def photo_list(folder: Path) -> list[dict]:
  out = []
  for raw in find_raws(folder):
    edit = load_edit(folder, raw.stem)
    if edit:
      original = preview_path(folder, raw.stem, "orig").exists()
      out.append(edit | {"stem": raw.stem, "original": original})
  return out


def update_edit(folder: Path, stem: str, body: dict) -> dict:
  edit = load_edit(folder, stem)
  if not edit:
    raise KeyError(stem)
  if "ajustes" in body:
    edit["ajustes"] = clamp_sliders(body["ajustes"] or {})
  if "versoes" in body:
    chosen = [v for v in VERSIONS if v in (body["versoes"] or [])]
    edit["versoes"] = chosen or ["cor"]
  if "pular" in body:
    edit["pular"] = bool(body["pular"])
  if "girar" in body:
    angle = int(body["girar"])
    if angle % 90:
      raise ValueError("girar só em múltiplos de 90")
    edit["girar"] = angle % 360
  save_edit(folder, edit)
  write_previews(folder, edit)
  return edit | {"stem": stem}


def trash(path: Path) -> None:
  """Manda pra lixeira do sistema (dá pra recuperar); nunca apaga de vez."""
  if path.exists():
    subprocess.run(["gio", "trash", str(path)], check=True, capture_output=True)


def delete_photo(folder: Path, stem: str) -> None:
  """O CR3 e os JPEGs exportados vão pra lixeira; o derivado (edição, cache) some."""
  edit = load_edit(folder, stem)
  if not edit:
    raise KeyError(stem)
  trash(folder / edit["foto"])
  for version in VERSIONS:
    trash(workdir(folder) / version / f"{stem}.jpg")
  derived = [edit_path(folder, stem), cache_path(folder, stem)]
  derived += [preview_path(folder, stem, v) for v in (*VERSIONS, "orig")]
  for path in derived:
    path.unlink(missing_ok=True)


def original_jpeg(folder: Path, stem: str) -> bytes | None:
  """O "antes" girado como a edição (o arquivo fica como a câmera gravou)."""
  file = preview_path(folder, stem, "orig")
  edit = load_edit(folder, stem)
  if not file.is_file() or not edit:
    return None
  if not edit.get("girar"):
    return file.read_bytes()
  buf = io.BytesIO()
  rotate(Image.open(file), edit).save(buf, "JPEG", quality=90)
  return buf.getvalue()


def handler(folder: Path) -> type[BaseHTTPRequestHandler]:
  page = (ASSETS / "review.html").read_text()
  config = json.dumps({"sliders": SLIDERS, "pasta": folder.name}).replace(
    "<", "\\u003c"
  )
  page = page.replace("__CONFIG__", config)
  previews = workdir(folder) / "previews"

  class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):  # sem log por requisição
      pass

    def send(self, code: int, body: bytes, kind: str) -> None:
      self.send_response(code)
      self.send_header("Content-Type", kind)
      self.send_header("Cache-Control", "no-store")
      self.end_headers()
      self.wfile.write(body)

    def send_json(self, data, code: int = 200) -> None:
      self.send(code, json.dumps(data, ensure_ascii=False).encode(), "application/json")

    def local(self) -> bool:
      """Recusa outro site aberto no navegador (DNS rebinding ou POST escondido)."""
      host = self.headers.get("Host")
      origin = self.headers.get("Origin") or f"http://{host}"
      port = self.server.server_address[1]
      known = (f"127.0.0.1:{port}", f"localhost:{port}")
      return host in known and origin == f"http://{host}"

    def do_GET(self):
      if not self.local():
        return self.send(403, b"so local", "text/plain")
      path = self.path.split("?")[0]
      if path == "/":
        return self.send(200, page.encode(), "text/html; charset=utf-8")
      if path == "/api/fotos":
        return self.send_json(photo_list(folder))
      if path.startswith("/img/"):
        name = Path(path).name  # só o nome: nada fora de previews/
        if name.endswith("-orig.jpg"):
          data = original_jpeg(folder, name.removesuffix("-orig.jpg"))
          if data:
            return self.send(200, data, "image/jpeg")
        elif (previews / name).is_file():
          return self.send(200, (previews / name).read_bytes(), "image/jpeg")
      return self.send(404, b"nada aqui", "text/plain")

    def do_POST(self):
      if not self.local():
        return self.send(403, b"so local", "text/plain")
      if not self.path.startswith("/api/foto/"):
        return self.send(404, b"nada aqui", "text/plain")
      parts = self.path.removeprefix("/api/foto/").split("/")
      stem = Path(parts[0]).name
      try:
        if parts[1:] == ["apagar"]:
          delete_photo(folder, stem)
          return self.send_json({"apagada": stem})
        size = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(size) or b"{}")
        return self.send_json(update_edit(folder, stem, body))
      except KeyError:
        return self.send_json({"erro": "foto não preparada"}, 404)
      except ValueError as error:
        return self.send_json({"erro": str(error)}, 400)
      except (OSError, subprocess.CalledProcessError) as error:
        erro = f"não consegui mandar pra lixeira: {error}"
        return self.send_json({"erro": erro}, 500)

  return Handler


def cmd_review(args: argparse.Namespace) -> int:
  folder = args.pasta.expanduser().resolve()
  if not photo_list(folder):
    print(f"❌ nada preparado em {folder}: rode o prepare antes", file=sys.stderr)
    return 2
  server = ThreadingHTTPServer(("127.0.0.1", args.port), handler(folder))
  url = f"http://127.0.0.1:{args.port}/"
  print(f"🖼️ revisão em {url} (Ctrl+C encerra; tudo já fica salvo)")
  if not args.no_open:
    webbrowser.open(url)
  try:
    server.serve_forever()
  except KeyboardInterrupt:
    pass
  return 0


# ---------- export ----------


def export_one(folder: Path, edit: dict, quality: int) -> str:
  raw = folder / edit["foto"]
  lin, camera = motor().load_raw(raw, half=False)
  exif = None
  if camera:
    tags = camera.getexif()
    tags[0x0112] = 1  # a imagem já sai girada
    exif = tags.tobytes()
  saved = []
  for version in edit["versoes"]:
    out = workdir(folder) / version / f"{raw.stem}.jpg"
    out.parent.mkdir(parents=True, exist_ok=True)
    render(lin, edit, version).save(out, quality=quality, exif=exif or b"")
    saved.append(f"{version}/{out.name}")
  return ", ".join(saved)


def cmd_export(args: argparse.Namespace) -> int:
  folder = args.pasta.expanduser().resolve()
  edits = [e for e in photo_list(folder) if not e["pular"]]
  if args.only:
    wanted = {Path(o).stem for o in args.only}
    edits = [e for e in edits if e["stem"] in wanted]
  if not edits:
    print("❌ nada pra exportar (prepare feito? --only certo?)", file=sys.stderr)
    return 2
  print(f"💾 {len(edits)} fotos, JPEG {args.quality}% ({args.workers} por vez)")
  failed = 0
  with ProcessPoolExecutor(args.workers) as pool:
    jobs = [pool.submit(export_one, folder, e, args.quality) for e in edits]
    for i, (edit, job) in enumerate(zip(edits, jobs, strict=True), 1):
      try:
        print(f"  [{i}/{len(edits)}] {job.result()}")
      except Exception as error:  # noqa: BLE001 - uma foto ruim não para o lote
        failed += 1
        print(f"  [{i}/{len(edits)}] ❌ {edit['foto']}: {error}", file=sys.stderr)
  print(f"✅ em {workdir(folder)}/cor e /pb")
  return 3 if failed else 0


# ---------- cli ----------


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
  parser = argparse.ArgumentParser(description="Fotos CR3 em lote")
  sub = parser.add_subparsers(dest="cmd", required=True)
  p = sub.add_parser("prepare", help="decodifica, prévias e folhas de contato")
  p.add_argument("pasta", type=Path)
  p.add_argument("--redo", action="store_true", help="refaz cache e folhas de tudo")
  p.add_argument("--sample", type=int, metavar="N", help="só N fotos sorteadas")
  p.add_argument("--workers", type=int, default=4)
  p.set_defaults(fn=cmd_prepare)
  a = sub.add_parser("apply", help="grava os ajustes sugeridos pra uma folha")
  a.add_argument("pasta", type=Path)
  a.add_argument("folha", help="sheet-01")
  a.add_argument("resposta", help="arquivo JSON, ou - pra entrada padrão")
  a.set_defaults(fn=cmd_apply)
  r = sub.add_parser("review", help="página local pra revisar e ajustar")
  r.add_argument("pasta", type=Path)
  r.add_argument("--port", type=int, default=8765)
  r.add_argument("--no-open", action="store_true", help="não abre o navegador")
  r.set_defaults(fn=cmd_review)
  e = sub.add_parser("export", help="JPEG em resolução cheia")
  e.add_argument("pasta", type=Path)
  e.add_argument(
    "--quality", type=int, default=95, choices=range(50, 101), metavar="50-100"
  )
  e.add_argument("--only", nargs="+", help="só estas fotos (IMG_0429 ...)")
  e.add_argument("--workers", type=int, default=2, help="cada uma usa ~4 GB")
  e.set_defaults(fn=cmd_export)
  return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
  args = parse_args(argv)
  return args.fn(args)


if __name__ == "__main__":
  sys.exit(main())
