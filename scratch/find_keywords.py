import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

keywords = [
    b'disableVillainChain',
    b'allPartsOFF',
    b'GpuCloth',
    b'SimulationBlend',
    b'SimulationStrength',
    b'ChainSubReduceDistance',
    b'WindFreezeRate',
    b'requestResetSimulation',
    b'hair'
]

for kw in keywords:
    for k, enc in [(kw, 'ascii'), (kw.decode('latin1').encode('utf-16le'), 'utf-16le')]:
        pos = 0
        while True:
            idx = d.find(k, pos)
            if idx == -1:
                break
            print(f'=== Found {kw.decode("latin1")} ({enc}) at {idx} ===')
            start = max(0, idx - 48)
            end = min(len(d), idx + len(k) + 48)
            print('  context:', repr(d[start:end]))
            pos = idx + len(k)
