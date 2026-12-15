import urllib.request, json
base = 'http://localhost:8899'
def get_j(url):
    r = urllib.request.Request(base + url)
    return json.loads(urllib.request.urlopen(r).read().decode())

try:
    cm = get_j('/api/explorer/singleton?typeName=chainsaw.CharacterManager')
    p_ctx = get_j('/api/explorer/method?address=' + cm['address'] + '&kind=managed&typeName=chainsaw.CharacterManager&methodName=getPlayerContextRef')
    body = get_j('/api/explorer/method?address=' + p_ctx['childAddress'] + '&kind=managed&typeName=chainsaw.PlayerBaseContext&methodName=get_BodyUpdater')
    actrl = get_j('/api/explorer/field?address=' + body['childAddress'] + '&kind=managed&typeName=' + body['childTypeName'] + '&fieldName=%3CAnimationController%3Ek__BackingField')
    orders = get_j('/api/explorer/field?address=' + actrl['childAddress'] + '&kind=managed&typeName=chainsaw.AnimationController&fieldName=_Orders')
    o_arr = get_j(f"/api/explorer/array?address={orders['childAddress']}&kind=managed&typeName=chainsaw.AnimationController.Order[]&offset=0&count=10")

    for o in o_arr.get('elements', []):
        lst = get_j(f"/api/explorer/field?address={o['address']}&kind=managed&typeName=chainsaw.AnimationController.Order&fieldName=%3CList%3Ek__BackingField")
        items = get_j(f"/api/explorer/field?address={lst['childAddress']}&kind=managed&typeName={lst['childTypeName']}&fieldName=_items")
        iarr = get_j(f"/api/explorer/array?address={items['childAddress']}&kind=managed&typeName={items['childTypeName']}&offset=0&count=10")
        for ci in iarr.get('elements', []):
            if not ci.get('address') or ci.get('isNull'): continue
            cu = get_j(f"/api/explorer/field?address={ci['address']}&kind=managed&typeName=chainsaw.AnimationController.ControlInfo&fieldName=%3CControlUnit%3Ek__BackingField")
            if 'IkArmFitUnit' in str(cu.get('childTypeName')):
                u_addr = cu['childAddress']
                arms = get_j(f"/api/explorer/field?address={u_addr}&kind=managed&typeName={cu['childTypeName']}&fieldName=_ArmFitList")
                arms_arr = get_j(f"/api/explorer/array?address={arms['childAddress']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData[]&offset=0&count=2")
                for a in arms_arr.get('elements', []):
                    lh = get_j(f"/api/explorer/field?address={a['address']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_LeftHand").get('value')
                    rr = get_j(f"/api/explorer/field?address={a['address']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_ReachRate").get('fields')
                    st = get_j(f"/api/explorer/field?address={a['address']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_Status").get('value')
                    tp = get_j(f"/api/explorer/field?address={a['address']}&kind=managed&typeName=chainsaw.IkArmFitUnit.ArmData&fieldName=_TargetPosition").get('fields')
                    print(f"Arm (Left={lh}): Status={st}, RR={rr}, TP={tp}")
except Exception as e:
    print("Error:", e)
