"""Renderizador ANSI minimalista de Markdown para o terminal (sem dependências)."""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

INLINE_CODE = re.compile(r"`([^`]+)`")
BOLD = re.compile(r"\*\*([^*]+)\*\*")
URL = re.compile(r"(https?://[^\s)>]+)")


class Palette:
  """Cores ANSI opcionais para saída em terminal."""

  def __init__(self, color: bool) -> None:
    self.color = color

  def _c(self, code: str, text: str) -> str:
    return f"\033[{code}m{text}\033[0m" if self.color else text

  def bold(self, text: str) -> str:
    return self._c("1", text)

  def dim(self, text: str) -> str:
    return self._c("2", text)

  def cyan(self, text: str) -> str:
    return self._c("36", text)

  def green(self, text: str) -> str:
    return self._c("32", text)

  def yellow(self, text: str) -> str:
    return self._c("33", text)

  def blue(self, text: str) -> str:
    return self._c("34", text)


def _format_inline(text: str, p: Palette) -> str:
  text = BOLD.sub(lambda m: p.bold(m.group(1)), text)
  text = INLINE_CODE.sub(lambda m: p.cyan(m.group(1)), text)
  text = URL.sub(lambda m: p.blue(m.group(1)), text)
  return text


def render_markdown(md: str, color: bool = True) -> str:
  """Converte Markdown simples (títulos, listas e blocos de código) em ANSI."""
  p = Palette(color)
  out: list[str] = []
  in_code = False

  for line in md.splitlines():
    if line.startswith("```"):
      in_code = not in_code
      bar = p.dim("  ┌────────────────────────────────────────────────────────")
      end = p.dim("  └────────────────────────────────────────────────────────")
      out.append(bar if in_code else end)
      continue

    if in_code:
      if "#" in line and not line.lstrip().startswith("#"):
        cmd, comment = line.split("#", 1)
        out.append(f"  {p.dim('│')} {p.green(cmd)}{p.dim('#' + comment)}")
      elif line.lstrip().startswith("#"):
        out.append(f"  {p.dim('│')} {p.dim(line)}")
      else:
        out.append(f"  {p.dim('│')} {p.green(line)}")
      continue

    if line.startswith("# "):
      title = line[2:].strip()
      out.append("")
      out.append(f"  {p.bold(p.yellow(title))}")
      out.append(f"  {p.dim('═' * len(title))}")
    elif line.startswith("## "):
      out.append("")
      out.append(f"  {p.bold(p.cyan(line[3:].strip()))}")
    elif line.startswith("- "):
      out.append(f"  {p.yellow('•')} {_format_inline(line[2:], p)}")
    elif re.match(r"^\d+\.\s+", line):
      num, rest = line.split(".", 1)
      out.append(f"  {p.yellow(num + '.')} {_format_inline(rest.lstrip(), p)}")
    elif line.strip() == "":
      out.append("")
    else:
      out.append(f"  {_format_inline(line, p)}")

  out.append("")
  return "\n".join(out)


def main(argv: list[str] | None = None) -> int:
  args = list(sys.argv[1:] if argv is None else argv)
  no_color = "--no-color" in args or bool(os.getenv("NO_COLOR"))
  paths = [a for a in args if a != "--no-color"]
  target = Path(paths[0]) if paths else Path(__file__).with_name("POST_INSTALL.md")
  use_color = (not no_color) and sys.stdout.isatty()
  print(render_markdown(target.read_text(encoding="utf-8"), color=use_color))
  return 0


if __name__ == "__main__":
  raise SystemExit(main())
