import requests
import json

lua_code = """
local go = nil
local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
if cm then
    local p_ctx = cm:call("getPlayerContextRef")
    if p_ctx then
        go = p_ctx:call("get_BodyGameObject") or p_ctx:call("get_GameObject")
    end
end
if not go then return "No player" end

local weapon_tf = nil
local p_ctx = cm:call("getPlayerContextRef")
local head = p_ctx:call("get_HeadUpdater")
local equip = head and head:call("get_Equipment")
local arms = equip and equip:call("getEquipWeapon")
local wgo = arms and arms:call("get_GameObject")
if wgo then weapon_tf = wgo:call("get_Transform") end

if not weapon_tf then return "No weapon" end

local joints = {}
local function get_all_joints(tf)
    local child = tf:call("get_Child")
    while child do
        local jname = child:call("get_Name")
        table.insert(joints, jname)
        get_all_joints(child)
        child = child:call("get_Next")
    end
end
get_all_joints(weapon_tf)

return json.dump_string(joints)
"""

res = requests.post("http://127.0.0.1:3000/api/lua/execute", json={"code": lua_code})
print(res.text)
