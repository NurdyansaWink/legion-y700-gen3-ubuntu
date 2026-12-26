# Builds the test DTB with the 13 MP main camera (GC13A0 + GT9772B AF motor) from the default DTB.
import re, subprocess, sys
d = '/tmp/tbcam/'
s = open(d + 'base.dts').read()
nxt = max(int(x, 16) for x in re.findall(r'phandle = <(0x[0-9a-f]+)>;', s)) + 1
P = {}
for k in ('mclk0', 'rst0', 'ldo1', 'ldo4', 'ldo5', 'vcm', 'sep', 'cep'):
    P[k] = nxt; nxt += 1
def block(text, start):  # end index (after "};") of the node whose "{" line starts at start; skips quoted strings
    i, depth, q = text.index('{', start), 0, False
    while True:
        c = text[i]
        if q:
            if c == '\\': i += 1
            elif c == '"': q = False
        elif c == '"': q = True
        elif c == '{': depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0: return text.index(';', i) + 1
        i += 1
def add_phandle(text, name, ph, lo=0, hi=None):
    hi = len(text) if hi is None else hi
    hits = [m for m in re.finditer(r'\n(\t+)' + re.escape(name) + r' \{\n', text[lo:hi])]
    assert len(hits) == 1, (name, len(hits))
    m = hits[0]; st = lo + m.start() + 1; en = block(text, st); ind = m.group(1)
    close = text.rindex('};', st, en)
    return text[:close] + '\t' + f'phandle = <{ph:#x}>;\n' + ind + text[close:], ind
# 1. pinctrl states for MCLK0 (gpio100) and reset (gpio11)
s, _ = add_phandle(s, 'cam0-default-state', P['mclk0'])
s, _ = add_phandle(s, 'cam0-reset-default-state', P['rst0'])
# 2. WL2868C LDOs 1, 4, 5 (only inside the regulator@35 node)
assert s.count('\tregulator@35 {') == 1
for ldo in ('ldo1', 'ldo4', 'ldo5'):
    st = s.index('\tregulator@35 {'); en = block(s, st)
    s, _ = add_phandle(s, ldo, P[ldo], st, en)
# 3. sensor + lens nodes replace the disabled stubs
# The AF motor's vdd is ldo5 (the module's 2.78 V AVDD rail), not ldo4: on ldo4 the GT9772B NACKs while the sensor is
# off (2026-12-25). This matches the DTB installed on the tablet; its boot test is still pending.
stub = re.compile(r'(\t+)camera@11 \{\n\t+compatible = "galaxycore,gc13a0";\n\t+reg = <0x11>;\n\t+status = "disabled";\n\t+\};\n\n\t+camera-lens@c \{\n\t+compatible = "giantec,gt9772b";\n\t+reg = <0x0c>;\n\t+status = "disabled";\n\t+\};')
m = stub.search(s); assert m and len(stub.findall(s)) == 1
i = m.group(1); t = '\t'
node = f'''{i}camera@11 {{
{i}{t}compatible = "galaxycore,gc13a0";
{i}{t}reg = <0x11>;
{i}{t}pinctrl-0 = <{P['mclk0']:#x} {P['rst0']:#x}>;
{i}{t}pinctrl-names = "default";
{i}{t}reset-gpios = <0x53 0x0b 0x01>;
{i}{t}clocks = <0xe6 0x60>;
{i}{t}assigned-clocks = <0xe6 0x60>;
{i}{t}assigned-clock-rates = <0x124f800>;
{i}{t}avdd-supply = <{P['ldo5']:#x}>;
{i}{t}dvdd-supply = <{P['ldo1']:#x}>;
{i}{t}dovdd-supply = <0xf5>;
{i}{t}orientation = <0x01>;
{i}{t}rotation = <0x5a>;
{i}{t}lens-focus = <{P['vcm']:#x}>;

{i}{t}port {{

{i}{t}{t}endpoint {{
{i}{t}{t}{t}data-lanes = <0x00 0x01 0x02 0x03>;
{i}{t}{t}{t}link-frequencies = <0x00 0x2160ec00>;
{i}{t}{t}{t}remote-endpoint = <{P['cep']:#x}>;
{i}{t}{t}{t}phandle = <{P['sep']:#x}>;
{i}{t}{t}}};
{i}{t}}};
{i}}};

{i}camera-lens@c {{
{i}{t}compatible = "giantec,gt9772b";
{i}{t}reg = <0x0c>;
{i}{t}vin-supply = <0xf5>;
{i}{t}vdd-supply = <{P['ldo5']:#x}>;
{i}{t}phandle = <{P['vcm']:#x}>;
{i}}};'''
s = s[:m.start()] + node + s[m.end():]
# 4. CAMSS port@3 (CSIPHY3) endpoint, same properties as the working port@5 endpoint
assert s.count('\tisp@acb6000 {') == 1
st = s.index('\tisp@acb6000 {'); en = block(s, st)
p5 = re.search(r'\n(\t+)port@5 \{\n', s[st:en]); p5s = st + p5.start() + 1; p5e = block(s, p5s)
ep5 = re.search(r'\n(\t+)endpoint \{\n(.*?)\n\t+\};', s[p5s:p5e], re.S)
props = [l.strip() for l in ep5.group(2).split('\n') if l.strip() and not re.match(r'(remote-endpoint|phandle) =', l.strip())]
print('port@5 endpoint props kept:', props)
p3 = re.search(r'\n(\t+)port@3 \{\n', s[st:en]); assert p3
p3s = st + p3.start() + 1; p3e = block(s, p3s); ind = p3.group(1)
close = s.rindex('};', p3s, p3e)
ep = (f'\n{ind}\tendpoint {{\n' + ''.join(f'{ind}\t\t{p}\n' for p in props) +
      f'{ind}\t\tremote-endpoint = <{P["sep"]:#x}>;\n{ind}\t\tphandle = <{P["cep"]:#x}>;\n{ind}\t}};\n{ind}')
s = s[:close].rstrip('\t') + ep + s[close:]
open(d + 'maincam.dts', 'w').write(s)
r = subprocess.run(['dtc', '-q', '-I', 'dts', '-O', 'dtb', '-o', d + 'platform-wl2868c-maincam.dtb', d + 'maincam.dts'], capture_output=True, text=True)
print('dtc rc', r.returncode, r.stderr.strip()[:400])
print('phandles', {k: hex(v) for k, v in P.items()})
