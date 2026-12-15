import urllib.request, urllib.parse, json

BASE = 'http://localhost:8899'
def get_json(path, params=None):
    url = BASE + path
    if params: url += '?' + urllib.parse.urlencode(params)
    try: return json.loads(urllib.request.urlopen(url, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

t1 = get_json('/api/explorer/type', {'typeName': 'chainsaw.IkArmFitUnit'})
print("=== chainsaw.IkArmFitUnit fields ===")
for f in t1.get('fields', []):
    print(f"  {f['name']} : {f['typeName']}")

print("=== chainsaw.IkArmFitUnit methods ===")
for m in t1.get('methods', []):
    print(f"  {m['signature']}")

t2 = get_json('/api/explorer/type', {'typeName': 'chainsaw.IkArmFitUnit.ArmData'})
print("=== chainsaw.IkArmFitUnit.ArmData fields ===")
for f in t2.get('fields', []):
    print(f"  {f['name']} : {f['typeName']}")

print("=== chainsaw.IkArmFitUnit.ArmData methods ===")
for m in t2.get('methods', []):
    print(f"  {m['signature']}")
