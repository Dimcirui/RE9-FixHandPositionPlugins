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

print("Monitoring PlayerBaseContext flags for 4 seconds (80 samples)...")
events = []
t_start = time.time()
while time.time() - t_start < 4.0:
    t_now = time.time() - t_start
    is_wall = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_IsGunWallHit'}).get('value')
    is_pump = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_IsPumpAction'}).get('value')
    is_shoot = get_json('/api/explorer/method', {'address': ctx_addr, 'kind': 'managed', 'typeName': 'chainsaw.PlayerBaseContext', 'methodName': 'get_IsShooting'}).get('value')
    events.append((t_now, is_shoot, is_pump, is_wall))
    time.sleep(0.05)

# Filter samples where any flag was True
interesting = [e for e in events if e[1] or e[2] or e[3]]
print(f"Total samples: {len(events)}, Active action samples: {len(interesting)}")
for e in interesting:
    print(f"  t={e[0]:.2f}s | Shoot={e[1]} | Pump={e[2]} | WallHit={e[3]}")
if not interesting:
    print("No active shots recorded during this 4-second window.")
