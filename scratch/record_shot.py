import urllib.request, urllib.parse, json, time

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
ctx_addr = p_ctx['childAddress']

head = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_HeadUpdater'})
equip = get_json('/api/explorer/method', {'address': head['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerHeadUpdater', 'methodName': 'get_Equipment'})
arms = get_json('/api/explorer/method', {'address': equip['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerEquipment', 'methodName': 'getEquipWeapon'})
wgo = get_json('/api/explorer/method', {'address': arms['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.Arms', 'methodName': 'get_GameObject'})
wtf = get_json('/api/explorer/method', {'address': wgo['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyGameObject'})
if not p_go.get('childAddress'):
    p_go = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_GameObject'})
p_tf = get_json('/api/explorer/method', {'address': p_go['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Transform'})

# Find joints
j_w_00 = post_json('/api/explorer/method', {'address': wtf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'getJointByName', 'args': [{'value': '_00', 'type': 'System.String'}]}).get('childAddress')
j_w_100 = post_json('/api/explorer/method', {'address': wtf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'getJointByName', 'args': [{'value': '_100', 'type': 'System.String'}]}).get('childAddress')
j_p_lw = post_json('/api/explorer/method', {'address': p_tf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'getJointByName', 'args': [{'value': 'L_Wep', 'type': 'System.String'}]}).get('childAddress')
j_p_hd = post_json('/api/explorer/method', {'address': p_tf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'getJointByName', 'args': [{'value': 'L_Hand', 'type': 'System.String'}]}).get('childAddress')

print("Starting 3-second recording at 20 samples/sec. Please shoot or cycle bolt now!")
samples = []
for i in range(60):
    t0 = time.time()
    w_pos = get_json('/api/explorer/method', {'address': wtf['childAddress'], 'kind': 'native', 'typeName': 'via.Transform', 'methodName': 'get_Position'}).get('value')
    # pump action
    is_pump = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_IsPumpAction'}).get('value')
    samples.append((time.time(), is_pump, w_pos))
    elapsed = time.time() - t0
    if elapsed < 0.05:
        time.sleep(0.05 - elapsed)

print(f"Recorded {len(samples)} samples:")
for s in samples[::5]:
    print(f"  t={s[0]:.2f}, is_pump={s[1]}, wep_pos={s[2]}")
