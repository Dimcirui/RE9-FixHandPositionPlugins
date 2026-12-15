import urllib.request, urllib.parse, json, time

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
arms = get_json('/api/explorer/method', {'address': equip['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerEquipment', 'methodName': 'getEquipWeapon'})
wgo = get_json('/api/explorer/method', {'address': arms['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.Arms', 'methodName': 'get_GameObject'})
wtf = get_json('/api/explorer/method', {'address': wgo['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyGameObject'})
if not p_go.get('childAddress'):
    p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_GameObject'})
p_tf = get_json('/api/explorer/method', {'address': p_go['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

# Let's read current positions
w_pos = get_json('/api/explorer/method', {'address': wtf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'get_Position'})
print("Equipped:", wid.get('value'))
print("Weapon pos:", w_pos.get('value'))

# Read player joints
joints = get_json('/api/explorer/method', {'address': p_tf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'get_Joints'})
j_arr = get_json('/api/explorer/array', {'address': joints['childAddress'], 'kind': 'native', 'typeName': 'via.Joint[]', 'offset': 0, 'count': 100})

j_sh, j_hd, j_lw = None, None, None
for el in j_arr.get('elements', []):
    name = get_json('/api/explorer/method', {'address': el['address'], 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Name'}).get('value')
    if name == 'L_UpperArm': j_sh = el['address']
    elif name == 'L_Hand': j_hd = el['address']
    elif name == 'L_Wep': j_lw = el['address']

p_sh = get_json('/api/explorer/method', {'address': j_sh, 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Position'})
p_hd = get_json('/api/explorer/method', {'address': j_hd, 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Position'})
p_lw = get_json('/api/explorer/method', {'address': j_lw, 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Position'})

print("Shoulder:", p_sh.get('value'))
print("Hand:    ", p_hd.get('value'))
print("Foregrip:", p_lw.get('value'))
