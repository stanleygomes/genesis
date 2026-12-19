"""Motor da skill photo: CR3 + preset (JSON) -> imagem.

Aproxima o pipeline do Camera Raw sem nada da Adobe (curva base, HSL, color
grading, P&B, grão). Constantes "mágicas" são calibradas no olho contra o JPEG
da câmera; mudou uma, confira as fotos antes de exportar lote.
"""

import io
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter, zoom

PRO_TO_XYZ = np.array(
  [
    [0.7976749, 0.1351917, 0.0313534],
    [0.2880402, 0.7118741, 0.0000857],
    [0.0, 0.0, 0.8252100],
  ]
)
D50_TO_D65 = np.array(
  [
    [0.9555766, -0.0230393, 0.0631636],
    [-0.0282895, 1.0099416, 0.0210077],
    [0.0122982, -0.0204830, 1.3299098],
  ]
)
XYZ_TO_SRGB = np.array(
  [
    [3.2404542, -1.5371385, -0.4985314],
    [-0.9692660, 1.8760108, 0.0415560],
    [0.0556434, -0.2040259, 1.0572252],
  ]
)
PRO_TO_SRGB = (XYZ_TO_SRGB @ D50_TO_D65 @ PRO_TO_XYZ).astype(np.float32)
LUMA = PRO_TO_XYZ[1].astype(np.float32)

# Curva base (perfil neutro), no domínio codificado. Aproxima o S do Adobe Standard.
BASE_CURVE = [
  (0, 0),
  (0.1, 0.05),
  (0.25, 0.19),
  (0.5, 0.52),
  (0.75, 0.8),
  (0.9, 0.93),
  (1, 1),
]
BANDS = [
  ("Red", 0),
  ("Orange", 30),
  ("Yellow", 60),
  ("Green", 120),
  ("Aqua", 180),
  ("Blue", 240),
  ("Purple", 270),
  ("Magenta", 300),
]
HUE_DEG_PER_UNIT = 0.3
# HSL do Camera Raw é mais suave que escalar a saturação HSV direto.
HSL_SAT_GAIN = 0.6
# Grão: força e tamanho do grão em relação à foto inteira.
GRAIN_GAIN = 0.025
# Peso dos canais no P&B: a luminância pura deixa vermelho quase preto.
GRAY_WEIGHTS = np.array([0.50, 0.40, 0.10], np.float32)
# Pele: o Hudson Yards leva a pele pra ~23° (amarelo-esverdeado, feio em bebê). Puxa
# os tons de pele de volta pro laranja/vermelho, suave, sem tocar no resto.
SKIN_HUE, SKIN_PULL, SKIN_SAT = 14.0, 0.5, 0.10


# ---------- utilitários ----------


def encode(x):
  x = np.maximum(x, 0)
  return np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055)


def decode(y):
  y = np.maximum(y, 0)
  return np.where(y <= 0.04045, y / 12.92, np.power((y + 0.055) / 1.055, 2.4))


def smooth(e0, e1, x):
  t = np.clip((x - e0) / (e1 - e0), 0, 1)
  return t * t * (3 - 2 * t)


def bump(p, center, width):
  return np.clip(1 - np.abs(p - center) / width, 0, 1) ** 2


def table_fn(table, top):
  """Aplica uma tabela por índice direto + interpolação linear (rápido em float32)."""
  table = np.asarray(table, np.float32)
  last = len(table) - 1
  scale = np.float32(last / top)

  def apply(v):
    x = np.clip(np.asarray(v, np.float32) * scale, 0, last - 1e-3)
    i = x.astype(np.int32)
    lo = table[i]
    return lo + (table[i + 1] - lo) * (x - i)

  return apply


def pchip(points):
  pts = sorted(dict(points).items())
  x, y = np.array(pts, dtype=np.float64).T
  grid = np.linspace(0, 1, 4096)
  return table_fn(PchipInterpolator(x, y, extrapolate=True)(grid), 1.0)


def lut(fn, top=4.0, size=16384):
  """Função ponto a ponto vira tabela: mesma curva, fração do custo."""
  return table_fn(fn(np.linspace(0, top, size, dtype=np.float32)), top)


def rgb_to_hsv(e):
  r, g, b = e[..., 0], e[..., 1], e[..., 2]
  mx, mn = e.max(-1), e.min(-1)
  d = mx - mn
  safe = np.where(d > 1e-6, d, 1)
  h = np.where(
    mx == r,
    ((g - b) / safe) % 6,
    np.where(mx == g, (b - r) / safe + 2, (r - g) / safe + 4),
  )
  h = np.where(d > 1e-6, h * 60, 0)
  s = np.where(mx > 1e-6, d / np.where(mx > 1e-6, mx, 1), 0)
  return h, s, mx


def hsv_to_rgb(h, s, v):
  h = (np.asarray(h) % 360) / 60
  i = np.floor(h).astype(int) % 6
  f = h - np.floor(h)
  p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
  r = np.choose(i, [v, q, p, p, t, v])
  g = np.choose(i, [t, v, v, q, p, p])
  b = np.choose(i, [p, p, t, v, v, q])
  return np.stack([r, g, b], -1).astype(np.float32)


def rgb_tone(e, fn):
  """Curva por canal preservando o matiz (RefBaselineRGBTone do DNG SDK).

  Aplica a curva no maior e no menor canal e interpola o do meio. Ao
  contrário de mexer só na luminância, o contraste aumenta a saturação,
  como no Camera Raw.
  """
  mx, mn = e.max(-1, keepdims=True), e.min(-1, keepdims=True)
  mx2, mn2 = fn(mx), fn(mn)
  span = np.where(mx - mn > 1e-6, mx - mn, 1)
  t = np.where(mx - mn > 1e-6, (e - mn) / span, 0)
  return (mn2 + (mx2 - mn2) * t).astype(np.float32)


# ---------- preset ----------

IDENTITY = [(0, 0), (255, 255)]


def load_preset(path):
  """Preset JSON: sliders com os nomes e a escala do Lightroom, curvas em 0-255."""
  data = json.loads(Path(path).read_text())
  values = data["sliders"] | {"ConvertToGrayscale": float(data["grayscale"])}
  curves = {f"ToneCurvePV2012{k}": v for k, v in data["curves"].items()}
  curves["ToneCurvePV2012"] = curves.pop("ToneCurvePV2012Master", IDENTITY)
  curves["LookToneCurvePV2012"] = data.get("final_curve", IDENTITY)
  curves = {k: [(x / 255, y / 255) for x, y in v] for k, v in curves.items()}
  return (lambda key, default=0.0: values.get(key, default)), curves


def neutral():
  return (lambda key, default=0.0: default), {}


# ---------- estágios ----------


def white_balance(lin, s):
  t, tint = s("IncrementalTemperature") / 100, s("IncrementalTint") / 100
  gains = np.array([1 + 0.3 * t, 1 - 0.3 * tint, 1 - 0.3 * t], np.float32)
  return lin * (gains / (gains @ LUMA))


def calibration(lin, s):
  cols = []
  for k, (name, hue) in enumerate([("Red", 0), ("Green", 120), ("Blue", 240)]):
    c = hsv_to_rgb(hue + s(f"{name}Hue") * HUE_DEG_PER_UNIT, 1.0, 1.0)
    scale = 1 + s(f"{name}Saturation") / 100
    cols.append(1 / 3 + scale * (c - c.mean()))
  m = np.stack(cols, 1)
  m = m / m.sum(1, keepdims=True)
  return lin @ m.T.astype(np.float32)


def tone(p, s):
  p = np.where(p > 0.8, 0.8 + 0.2 * np.tanh((p - 0.8) / 0.2), p)
  c = s("Contrast2012") / 100
  p = p + c * 2.0 * (p - 0.5) * p * (1 - p)
  p = p + s("Highlights2012") / 100 * 0.15 * bump(p, 0.75, 0.3)
  p = p + s("Shadows2012") / 100 * 0.15 * bump(p, 0.25, 0.3)
  p = p + s("Whites2012") / 100 * 0.12 * smooth(0.5, 1.0, p)
  p = p + s("Blacks2012") / 100 * 0.08 * (1 - smooth(0.0, 0.35, p))
  p = pchip(BASE_CURVE)(p)
  splits = [
    0,
    s("ParametricShadowSplit", 25) / 100,
    s("ParametricMidtoneSplit", 50) / 100,
    s("ParametricHighlightSplit", 75) / 100,
    1,
  ]
  names = ["Shadows", "Darks", "Lights", "Highlights"]
  out = p.copy()
  for i, name in enumerate(names):
    a, b = splits[i], splits[i + 1]
    out = out + s(f"Parametric{name}") / 100 * 0.12 * bump(p, (a + b) / 2, b - a)
  return np.clip(out, 0, 1)


def blur(p, sigma):
  """Gaussiano; raio grande roda numa cópia reduzida (é liso: some o custo)."""
  f = int(sigma // 4)
  if f < 2:
    return gaussian_filter(p, sigma)
  h, w = (p.shape[0] // f) * f, (p.shape[1] // f) * f
  small = p[:h, :w].reshape(h // f, f, w // f, f).mean((1, 3))
  small = gaussian_filter(small, sigma / f)
  big = zoom(small, (p.shape[0] / small.shape[0], p.shape[1] / small.shape[1]), order=1)
  return big[: p.shape[0], : p.shape[1]]


def local_contrast(e, amount, sigma):
  if not amount:
    return e
  p = e @ LUMA
  detail = p - blur(p, sigma)
  return e + (amount * detail * 4 * p * (1 - p))[..., None]


def presence(e, s):
  d = s("Dehaze") / 100
  if d:
    lift = 0.04 * d
    e = (e - lift) / (1 - lift)
  size = max(e.shape[:2])
  e = local_contrast(e, 0.5 * d, size * 0.03)
  e = local_contrast(e, s("Clarity2012") / 100, size * 0.01)
  return local_contrast(e, s("Texture") / 100 * 0.5, 2)


def point_curves(e, curves, prefix=""):
  identity = [(0, 0), (1, 1)]
  master = curves.get(f"{prefix}ToneCurvePV2012", identity)
  if master != identity:
    e = pchip(master)(e)
  for k, ch in enumerate(["Red", "Green", "Blue"]):
    pts = curves.get(f"{prefix}ToneCurvePV2012{ch}", identity)
    if pts != identity:
      e[..., k] = pchip(pts)(e[..., k])
  return e


def band_weights(h):
  centers = [c for _, c in BANDS] + [360]
  w = np.zeros(h.shape + (8,), np.float32)
  for i in range(8):
    c0, c1 = centers[i], centers[i + 1]
    seg = (h >= c0) & (h < c1)
    t = (h - c0) / (c1 - c0)
    w[..., i] += np.where(seg, 1 - t, 0)
    w[..., (i + 1) % 8] += np.where(seg, t, 0)
  return w


def hsl(e, s):
  h, sat, v = rgb_to_hsv(np.clip(e, 0, 1))
  w = band_weights(h)
  vals = {
    k: np.array([s(f"{k}Adjustment{n}") for n, _ in BANDS], np.float32)
    for k in ("Hue", "Saturation", "Luminance")
  }
  h = h + (w @ vals["Hue"]) * HUE_DEG_PER_UNIT
  sat = sat * (1 + (w @ vals["Saturation"]) / 100 * HSL_SAT_GAIN)
  v = v * (1 + (w @ vals["Luminance"]) / 100 * 0.3 * sat)
  vib = s("Vibrance") / 100
  sat = sat * (1 + vib * (1 - sat) * 0.8)
  sat = np.clip(sat * (1 + s("Saturation") / 100), 0, 1)
  return hsv_to_rgb(h, sat, v)


def grayscale(e, s):
  """P&B com o mixer de 8 cores: cada faixa clareia/escurece o que tinha a cor."""
  mixer = np.array([s(f"GrayMixer{n}") for n, _ in BANDS], np.float32)
  y = encode(decode(np.clip(e, 0, 1)) @ GRAY_WEIGHTS)
  if mixer.any():  # mixer zerado (o Monochrome) dispensa o HSV, a parte cara
    h, sat, _ = rgb_to_hsv(np.clip(e, 0, 1))
    y = y * (1 + (band_weights(h) @ mixer) / 100 * 0.5 * sat)
  return np.repeat(y[..., None], 3, -1).astype(np.float32)


def tint_vec(hue):
  c = hsv_to_rgb(hue, 1.0, 1.0)
  return c - c.mean()


def color_grade(e, s):
  p = np.clip(e @ LUMA, 0, 1)[..., None]
  zones = {
    "Shadow": (1 - p) ** 2,
    "Highlight": p**2,
    "Midtone": 2 * p * (1 - p),
    "Global": np.ones_like(p),
  }
  legacy = {"Shadow": "SplitToningShadow", "Highlight": "SplitToningHighlight"}
  for zone, mask in zones.items():
    hue, sat = s(f"ColorGrade{zone}Hue"), s(f"ColorGrade{zone}Sat")
    if not sat and zone in legacy:
      hue, sat = s(f"{legacy[zone]}Hue"), s(f"{legacy[zone]}Saturation")
    if sat:
      e = e + mask * (sat / 100 * 0.3) * tint_vec(hue)
    lum = s(f"ColorGrade{zone}Lum")
    if lum:
      e = e + mask * (lum / 100 * 0.2)
  tint = s("ShadowTint") / 100
  if tint:
    e[..., 1] -= tint * 0.05 * (1 - smooth(0, 0.5, p[..., 0]))
  return e


def skin(e):
  h, sat, v = rgb_to_hsv(np.clip(e, 0, 1))
  hue = np.where(h > 300, h - 360, h)  # vermelho perto de 360 conta como pele
  w = np.clip(1 - np.abs(hue - 25) / 30, 0, 1)
  w = w * smooth(0.05, 0.12, sat) * (1 - smooth(0.5, 0.8, sat))
  hue = hue + SKIN_PULL * w * (SKIN_HUE - hue)
  return hsv_to_rgb(hue % 360, np.clip(sat * (1 + SKIN_SAT * w), 0, 1), v)


def finish(e, s, seed=0):
  hgt, wid = e.shape[:2]
  amt = s("PostCropVignetteAmount") / 100
  if amt:
    yy, xx = np.mgrid[-1 : 1 : hgt * 1j, -1 : 1 : wid * 1j]
    e = e * (1 + amt * 0.8 * ((xx**2 + yy**2) / 2))[..., None]
  grain = s("GrainAmount") / 100
  if grain:
    rng = np.random.default_rng(seed)
    noise = gaussian_filter(
      rng.standard_normal((hgt, wid)), max(s("GrainSize", 25) / 25 * wid / 3000, 0.5)
    )
    p = np.clip(e @ LUMA, 0, 1)
    mask = 0.4 + 2.4 * p * (1 - p)  # grão aparece mais nos meios-tons
    e = e + (grain * GRAIN_GAIN * mask * noise / noise.std())[..., None]
  return e


def with_deltas(s, deltas):
  return lambda key, default=0.0: s(key, default) + deltas.get(key, 0.0)


# ---------- pipeline ----------


def render(lin, ev, s, curves):
  lin = lin * np.float32(2 ** (ev + s("Exposure2012")))
  lin = calibration(white_balance(lin, s), s)
  e = rgb_tone(encode(lin).astype(np.float32), lut(lambda p: tone(p, s)))
  e = presence(e, s)
  e = point_curves(np.clip(e, 0, 1), curves)
  e = grayscale(e, s) if s("ConvertToGrayscale") else hsl(e, s)
  e = point_curves(np.clip(e, 0, 1), curves, prefix="Look")
  e = color_grade(e, s)
  e = finish(e if s("ConvertToGrayscale") else skin(e), s)
  srgb = decode(np.clip(e, 0, 1)) @ PRO_TO_SRGB.T
  return (np.clip(encode(srgb), 0, 1) * 255 + 0.5).astype(np.uint8)


def match_exposure(lin, camera):
  """EV que deixa a mediana de luminância igual à do JPEG da câmera."""
  small = lin[::8, ::8]
  target = np.median(np.asarray(camera.convert("L"), np.float32) / 255)
  s, curves = neutral()
  ev = 0.0
  for _ in range(4):
    out = render(small, ev, s, curves).astype(np.float32) / 255
    ours = np.median(out @ np.array([0.2126, 0.7152, 0.0722], np.float32))
    ev += float(np.log2(decode(target) / max(decode(ours), 1e-4)))
  return ev


def load_raw(path, half):
  import rawpy  # só aqui: o resto do motor roda sem LibRaw (testes, prévia)

  with rawpy.imread(str(path)) as raw:
    rgb = raw.postprocess(
      use_camera_wb=True,
      output_color=rawpy.ColorSpace.ProPhoto,
      gamma=(1, 1),
      no_auto_bright=True,
      output_bps=16,
      half_size=half,
    )
    thumb = raw.extract_thumb()
  camera = None
  if thumb.format == rawpy.ThumbFormat.JPEG:
    camera = ImageOps.exif_transpose(Image.open(io.BytesIO(thumb.data))).convert("RGB")
  return rgb.astype(np.float32) / 65535, camera
