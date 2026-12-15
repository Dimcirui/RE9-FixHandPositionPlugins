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

p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyGameObject'})
if not p_go.get('childAddress'):
    p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_GameObject'})
p_tf = get_json('/api/explorer/method', {'address': p_go['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

joints = get_json('/api/explorer/method', {'address': p_tf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'get_Joints'})
j_arr = get_json('/api/explorer/array', {'address': joints['childAddress'], 'kind': 'native', 'typeName': 'via.Joint[]', 'offset': 0, 'count': 200})

player_wep_joints = []
for el in j_arr.get('elements', []):
    name = get_json('/api/explorer/method', {'address': el['address'], 'kind': 'native', 'typeName': 'via.Joint', 'methodName': 'get_Name'}).get('value')
    if any(k in name.lower() for k in ['wep', 'hand', 'hold', 'arm']):
        player_wep_joints.append((name, el['address']))

print("Player joints related to hand/wep:")
for name, addr in player_wep_joints:
    print(f"  {name}")
