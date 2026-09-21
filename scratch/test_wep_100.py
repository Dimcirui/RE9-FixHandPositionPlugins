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
head = get_json('/api/explorer/method', {'address': p_ctx['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_HeadUpdater'})
equip = get_json('/api/explorer/method', {'address': head['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerHeadUpdater', 'methodName': 'get_Equipment'})
arms = get_json('/api/explorer/method', {'address': equip['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerEquipment', 'methodName': 'getEquipWeapon'})
wgo = get_json('/api/explorer/method', {'address': arms['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.Arms', 'methodName': 'get_GameObject'})
wtf = get_json('/api/explorer/method', {'address': wgo['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

j100 = post_json('/api/explorer/method', {
    'address': wtf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'getJointByName',
    'args': [{'value': '_100', 'type': 'System.String'}]
})
print("j100 on weapon:", j100)

if j100.get('childAddress'):
    pos = get_json('/api/explorer/method', {'address': j100['childAddress'], 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Position'})
    print("j100 position:", pos)
