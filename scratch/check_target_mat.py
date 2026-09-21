import urllib.request, urllib.parse, json

BASE = 'http://localhost:8899'
def get_json(path, params=None):
    url = BASE + path
    if params: url += '?' + urllib.parse.urlencode(params)
    try: return json.loads(urllib.request.urlopen(url, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

def post_json(path, data):
    url = BASE + path
    req = urllib.request.Request(url, data=json.dumps(data).encode(), headers={'Content-Type': 'application/json'})
    try: return json.loads(urllib.request.urlopen(req, timeout=3).read().decode())
    except Exception as e: return {'error': str(e)}

cm = get_json('/api/explorer/singleton', {'typeName': 'chainsaw.CharacterManager'})
p_ctx = get_json('/api/explorer/method', {'address': cm['address'], 'kind': 'managed', 'typeName': 'chainsaw.CharacterManager', 'methodName': 'getPlayerContextRef'})
bup = get_json('/api/explorer/method', {'address': p_ctx['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyUpdater'})
driver = get_json('/api/explorer/method', {'address': bup['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBodyUpdater', 'methodName': 'get_WeaponArmFitDriver'})
unit = get_json('/api/explorer/method', {'address': driver['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBodyWeaponArmFitDriver', 'methodName': 'get_armFit'})
print("armFit unit:", unit)

tgt0 = post_json('/api/explorer/method', {
    'address': unit['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.IkArmFitUnit', 'methodName': 'GetTarget',
    'args': [{'value': 0, 'type': 'System.Int32'}]
})
print("GetTarget(0):", tgt0)

tgt1 = post_json('/api/explorer/method', {
    'address': unit['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.IkArmFitUnit', 'methodName': 'GetTarget',
    'args': [{'value': 1, 'type': 'System.Int32'}]
})
print("GetTarget(1):", tgt1)
