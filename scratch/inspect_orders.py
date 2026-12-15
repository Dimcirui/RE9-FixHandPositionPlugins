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

# Get body updater -> components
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
arr = get_json(f"/api/explorer/field?address={orders['childAddress']}&kind=managed&typeName={orders['childTypeName']}&fieldName=_Items")
if not arr.get('childAddress'):
    arr = orders

print("Orders:", orders)
