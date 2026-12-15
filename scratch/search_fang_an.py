import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

log_file = r'C:\Users\Motoka\.gemini\antigravity-ide\brain\1aeee81d-ed92-40df-bebd-4ccf1ec99c24\.system_generated\logs\transcript_full.jsonl'
with open(log_file, 'r', encoding='utf-8', errors='ignore') as f:
    for line in f:
        data = json.loads(line)
        content = data.get('content', '')
        if '方案' in content:
            print(f'Step {data.get("step_index")}:')
            lines = content.split('\n')
            for l in lines:
                if '方案' in l:
                    print('  ', l.strip())
