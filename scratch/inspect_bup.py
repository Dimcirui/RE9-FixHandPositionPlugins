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

# Let's inspect PlayerBodyUpdater methods
t_bup = get_json('/api/explorer/type', {'typeName': 'chainsaw.PlayerBodyUpdater'})
for m in t_bup.get('methods', []):
    if 'arm' in m['signature'].lower() or 'ik' in m['signature'].lower() or 'fit' in m['signature'].lower():
        print("BUP method:", m['signature'])
