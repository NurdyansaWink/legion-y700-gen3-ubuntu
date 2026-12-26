import os, struct
N = "/proc/device-tree/soc@0/cci@ac16000/i2c-bus@0/regulator@35/regulators"
def u32(p):
    try: return struct.unpack(">I", open(p, "rb").read()[:4])[0]
    except Exception: return None
for l in sorted(os.listdir(N)):
    d = os.path.join(N, l)
    if not os.path.isdir(d): continue
    nm = open(d + "/regulator-name", "rb").read().rstrip(b"\0").decode() if os.path.exists(d + "/regulator-name") else "-"
    mn, mx = u32(d + "/regulator-min-microvolt"), u32(d + "/regulator-max-microvolt")
    extra = [p for p in os.listdir(d) if p.startswith("regulator-") and p not in ("regulator-name", "regulator-min-microvolt", "regulator-max-microvolt")]
    print(f"{l}: {nm} min={mn} max={mx} {' '.join(extra)}")
