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

# Get body updater -> IkArmFitUnit
bup = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_BodyUpdater'})
unit = get_json('/api/explorer/method', {'address': bup['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.PlayerBodyUpdater', 'methodName': 'get_IkArmFitUnit'})
print("IkArmFitUnit:", unit)

# Let's inspect fields of IkArmFitUnit
t = get_json('/api/explorer/type', {'typeName': 'chainsaw.IkArmFitUnit'})
for f in t.get('fields', []):
    val = get_json('/api/explorer/field', {'address': unit['childAddress'], 'kind': 'managed', 'typeName': 'chainsaw.IkArmFitUnit', 'fieldName': f['name']})
    print(f"  Field {f['name']} ({f['typeName']}):", val.get('value') if not val.get('isObject') else val.get('childAddress'))
