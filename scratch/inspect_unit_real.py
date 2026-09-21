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

# Get components
comps = get_json('/api/explorer/method', {'address': p_go['childAddress'], 'kind': 'native', 'typeName': 'via.GameObject', 'methodName': 'get_Components'})
c_arr = get_json(f"/api/explorer/array?address={comps['childAddress']}&kind=native&typeName=via.Component[]&offset=0&count=30")

anim_ctrl = None
for c in c_arr.get('elements', []):
    c_info = get_json(f"/api/explorer/object?address={c['address']}&kind=managed")
    if 'AnimationController' in c_info.get('typeName', ''):
        anim_ctrl = c['address']
        break

orders = get_json(f"/api/explorer/field?address={anim_ctrl}&kind=managed&typeName=chainsaw.AnimationController&fieldName=_Orders")
arr = get_json(f"/api/explorer/array?address={orders['childAddress']}&kind=managed&typeName=chainsaw.AnimationControlUserData.Order[]&offset=0&count=20")

for el in arr.get('elements', []):
    order_addr = el['address']
    lst = get_json(f"/api/explorer/field?address={order_addr}&kind=managed&typeName=chainsaw.AnimationControlUserData.Order&fieldName=%3CList%3Ek__BackingField")
    cnt = get_json(f"/api/explorer/method?address={lst['childAddress']}&kind=managed&typeName={lst['childTypeName']}&methodName=get_Count").get('value', 0)
    for i in range(cnt):
        cu = get_json(f"/api/explorer/method?address={lst['childAddress']}&kind=managed&typeName={lst['childTypeName']}&methodName=get_Item&args=[{i}]")
        if 'IkArmFitUnit' in cu.get('childTypeName', ''):
            unit_addr = cu['childAddress']
            print("Found IkArmFitUnit:", unit_addr)
            # Inspect fields of this IkArmFitUnit
            t = get_json('/api/explorer/type', {'typeName': 'chainsaw.IkArmFitUnit'})
            for f in t.get('fields', []):
                val = get_json(f"/api/explorer/field?address={unit_addr}&kind=managed&typeName=chainsaw.IkArmFitUnit&fieldName={f['name']}")
                print(f"  {f['name']}:", val.get('value') if not val.get('isObject') else val.get('childAddress'))
