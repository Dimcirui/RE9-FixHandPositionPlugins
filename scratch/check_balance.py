import re

openers = {'function', 'then', 'do', 'repeat'}
closers = {'end', 'until'}

for filename in ['joint_wep_fix_re4.lua', 'WepJointFix/lhand_ik.lua']:
    with open(filename, 'r', encoding='utf-8') as f:
        text = f.read()
    text = re.sub(r'--\[\[.*?\]\]', '', text, flags=re.DOTALL)
    text = re.sub(r'--.*$', '', text, flags=re.MULTILINE)
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    text = re.sub(r"'(?:\\.|[^'\\])*'", "''", text)
    tokens = re.findall(r'\b(?:function|then|do|repeat|end|until)\b', text)
    depth = 0
    for t in tokens:
        if t in openers:
            depth += 1
        elif t in closers:
            depth -= 1
    print(filename, 'Clean block balance depth:', depth)
