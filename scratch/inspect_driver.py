import urllib.request, urllib.parse, json

BASE = 'http://localhost:8899'
def get_json(path, params=None):
    url = BASE + path
    if params: url += '?' + urllib.parse.urlencode(params)
    try: return json.loads(urllib.request.urlopen(url, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

t = get_json('/api/explorer/type', {'typeName': 'chainsaw.WeaponArmFitDriver'})
print("=== chainsaw.WeaponArmFitDriver fields ===")
for f in t.get('fields', []):
    print(f"  {f['name']} : {f['typeName']}")

print("=== chainsaw.WeaponArmFitDriver methods ===")
for m in t.get('methods', []):
    print(f"  {m['signature']}")
