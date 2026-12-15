import urllib.request, urllib.parse, json

BASE = 'http://localhost:8899'
def get_json(path, params=None):
    url = BASE + path
    if params: url += '?' + urllib.parse.urlencode(params)
    try: return json.loads(urllib.request.urlopen(url, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

cm = get_json('/api/explorer/singleton', {'typeName': 'chainsaw.CharacterManager'})
p_ctx = get_json('/api/explorer/method', {'address': cm['address'], 'kind': 'managed', 'typeName': 'chainsaw.CharacterManager', 'methodName': 'getPlayerContextRef'})
bup = get_json('/api/explorer/method', {'address': p_ctx['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyUpdater'})
driver = get_json('/api/explorer/method', {'address': bup['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBodyUpdater', 'methodName': 'get_WeaponArmFitDriver'})
d_addr = driver['childAddress']
print("Driver Address:", d_addr)

t = get_json('/api/explorer/type', {'typeName': 'chainsaw.PlayerBodyWeaponArmFitDriver'})
for f in t.get('fields', []):
    val = get_json(f"/api/explorer/field?address={d_addr}&kind=managed&typeName=chainsaw.PlayerBodyWeaponArmFitDriver&fieldName={f['name']}")
    v = val.get('value') if not val.get('isObject') else val.get('childAddress')
    print(f"  {f['name']}: {v}")
