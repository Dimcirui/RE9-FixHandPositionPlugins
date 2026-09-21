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

for m in ['get_armReach', 'get_L0', 'get_L1', 'get_weaponLerpTime', 'get_correctionRate', 'get_restrictionHandRate', 'get_weaponDistance']:
    val = get_json('/api/explorer/method', {'address': d_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBodyWeaponArmFitDriver', 'methodName': m})
    print(f"{m}: {val.get('value')}")
