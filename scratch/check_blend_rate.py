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
p_go = get_json('/api/explorer/method', {'address': p_ctx['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyGameObject'})
if not p_go.get('childAddress'):
    p_go = get_json('/api/explorer/method', {'address': p_ctx['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_GameObject'})

comps = get_json('/api/explorer/method', {'address': p_go['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Components'})
c_arr = get_json(f"/api/explorer/array?address={comps['childAddress']}&kind=native&typeName=via.Component[]&offset=0&count=30")

for c in c_arr.get('elements', []):
    c_info = get_json(f"/api/explorer/object?address={c['address']}&kind=managed")
    if 'AnimationController' in c_info.get('typeName', ''):
        anim_ctrl = c['address']
        break

# Call find_arm_data logic
t_ac = get_json('/api/explorer/type', {'typeName': 'chainsaw.AnimationController'})
orders = get_json(f"/api/explorer/field?address={anim_ctrl}&kind=managed&typeName=chainsaw.AnimationController&fieldName=_Orders")
# List
cnt = get_json(f"/api/explorer/method?address={orders['childAddress']}&kind=managed&typeName={orders['childTypeName']}&methodName=get_Count").get('value', 0)
for i in range(cnt):
    order = post_json('/api/explorer/method', {
        'address': orders['childAddress'], 'kind': 'managed', 'typeName': orders['childTypeName'], 'methodName': 'get_Item',
        'args': [{'value': i, 'type': 'System.Int32'}]
    })
    lst = get_json(f"/api/explorer/field?address={order['childAddress']}&kind=managed&typeName=chainsaw.AnimationControlUserData.Order&fieldName=%3CList%3Ek__BackingField")
    lcnt = get_json(f"/api/explorer/method?address={lst['childAddress']}&kind=managed&typeName={lst['childTypeName']}&methodName=get_Count").get('value', 0)
    for j in range(lcnt):
        cu = post_json('/api/explorer/method', {
            'address': lst['childAddress'], 'kind': 'managed', 'typeName': lst['childTypeName'], 'methodName': 'get_Item',
            'args': [{'value': j, 'type': 'System.Int32'}]
        })
        if 'IkArmFitUnit' in cu.get('childTypeName', ''):
            unit_addr = cu['childAddress']
            u_br = get_json(f"/api/explorer/field?address={unit_addr}&kind=managed&typeName=chainsaw.IkArmFitUnit&fieldName=_BlendRate")
            print("IkArmFitUnit _BlendRate:", u_br.get('value'))
            arm_list = get_json(f"/api/explorer/field?address={unit_addr}&kind=managed&typeName=chainsaw.IkArmFitUnit&fieldName=_ArmFitList")
            acnt = get_json(f"/api/explorer/method?address={arm_list['childAddress']}&kind=managed&typeName={arm_list['childTypeName']}&methodName=get_Length").get('value', 0)
            for k in range(acnt):
                arm = get_json(f"/api/explorer/array?address={arm_list['childAddress']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData[]&offset={k}&count=1")
                el = arm['elements'][0]['address']
                is_left = get_json(f"/api/explorer/field?address={el}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_LeftHand").get('value')
                br = get_json(f"/api/explorer/field?address={el}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_BlendRate").get('value')
                rr = get_json(f"/api/explorer/field?address={el}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_ReachRate")
                print(f"  Arm[{k}] isLeft={is_left}, BlendRate={br}, ReachRate={rr.get('fields')}")
