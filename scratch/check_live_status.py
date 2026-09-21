import urllib.request, urllib.parse, json

BASE = 'http://localhost:8899'
def get_json(path, params=None):
    url = BASE + path
    if params: url += '?' + urllib.parse.urlencode(params)
    try: return json.loads(urllib.request.urlopen(url, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

cm = get_json('/api/explorer/singleton', {'typeName': 'chainsaw.CharacterManager'})
p_ctx = get_json('/api/explorer/method', {'address': cm['address'], 'kind': 'managed', 'typeName': 'chainsaw.CharacterManager', 'methodName': 'getPlayerContextRef'})
ctx_addr = p_ctx['childAddress']

head = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_HeadUpdater'})
equip = get_json('/api/explorer/method', {'address': head['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerHeadUpdater', 'methodName': 'get_Equipment'})
wid = get_json('/api/explorer/method', {'address': equip['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerEquipment', 'methodName': 'get_EquipWeaponID'})
print("Live Weapon ID:", wid.get('value'))

is_pump = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_IsPumpAction'})
print("IsPumpAction:", is_pump.get('value'))
