-- photo_leftgun_unset.lua : only move the L_Arm_Hand left gun to PhotoObject, keep orig pos
local _photo_bridge = nil
local _photo_get_active = nil
local _photo_field = nil
local _gm_cached = nil

-- perf caches: typedef + PlayerEquipment component were re-resolved every frame
local _sm_tdef = nil
local function sm_tdef()
  if not _sm_tdef then _sm_tdef = sdk.find_type_definition("via.SceneManager") end
  return _sm_tdef
end
local _pe_cache = nil
local _pe_cache_addr = nil
local function get_pe(player)
  if not player then return nil end
  local addr = player:get_address()
  if _pe_cache and _pe_cache_addr == addr then return _pe_cache end
  local pe = nil
  pcall(function() pe = player:call("getComponent(System.Type)", sdk.typeof("app.PlayerEquipment")) end)
  if pe then _pe_cache = pe; _pe_cache_addr = addr end
  return pe
end

local function is_photo()
  if not _gm_cached then
    _gm_cached = sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
  end
  local gm = _gm_cached
  if not gm then return false end

  if _photo_bridge and _photo_get_active then
    local ok, active = pcall(_photo_get_active.call, _photo_get_active, _photo_bridge)
    if ok and active ~= nil then return active == true end
  end

  local bridge = nil
  pcall(function() bridge = gm:call("get_PhotoMode") end)
  if not bridge then
    if not _photo_field then
      pcall(function() _photo_field = gm:get_type_definition():get_field("<PhotoMode>k__BackingField") end)
    end
    if _photo_field then
      pcall(function() bridge = _photo_field:get_data(gm) end)
    end
  end

  if bridge then
    _photo_bridge = bridge
    if not _photo_get_active then
      pcall(function()
        local td = bridge:get_type_definition()
        if td then _photo_get_active = td:get_method("get_Active") end
      end)
    end
    if _photo_get_active then
      local ok, active = pcall(_photo_get_active.call, _photo_get_active, bridge)
      if ok and active ~= nil then return active == true end
    end
    local ok, active = pcall(bridge.call, bridge, "get_Active")
    if ok and active ~= nil then return active == true end
  end
  return false
end
local saved_orig=nil
local saved_orig_pos=nil
local saved_orig_rot=nil
local saved_hidden={}
re.on_application_entry("LateUpdateBehavior", function()
  if not is_photo() then
    if saved_orig or next(saved_hidden) then
      local sm=sdk.get_native_singleton("via.SceneManager")
      local scene=sm and sdk.call_native_func(sm,sm_tdef(),"get_CurrentScene")
      local player=scene and scene:call("findGameObject(System.String)","cp_A000")
      local pt=player and player:call("get_Transform")
      if pt then
        if saved_orig then
          local ok,wt=pcall(saved_orig.call,saved_orig,"get_Transform")
          if ok and wt then
            pcall(function() wt:call("set_Parent(via.Transform)",pt) end)
            pcall(function() wt:call("set_ParentJoint(System.String)","L_Arm_Hand") end)
          end
          saved_orig=nil
          saved_orig_pos=nil
          saved_orig_rot=nil
        end
        for addr,info in pairs(saved_hidden) do
          local go=info.go
          local ok,wt=pcall(go.call,go,"get_Transform")
          if ok and wt then
            pcall(function() wt:call("set_Parent(via.Transform)",pt) end)
            pcall(function() wt:call("set_ParentJoint(System.String)","L_Arm_Hand") end)
            pcall(function() go:call("set_DrawSelf",false) end)
          end
        end
        saved_hidden={}
      end
      log.info("[PhotoFix] restore")
    end
    return
  end
  local sm=sdk.get_native_singleton("via.SceneManager")
  local scene=sm and sdk.call_native_func(sm,sm_tdef(),"get_CurrentScene")
  if not scene then return end
  local player=scene:call("findGameObject(System.String)","cp_A000")
  local photo=scene:call("findGameObject(System.String)","PlayerPhotoObject")
  if not player or not photo then return end
  local pt=player:call("get_Transform")
  local photo_t=photo:call("get_Transform")
  if not pt or not photo_t then return end
  local cur_name="arm0007"
  do
    local pe=get_pe(player)
    if pe then
      local ok,eid=pcall(pe.get_field,pe,"<EquipWeaponID>k__BackingField")
      if ok and eid then local ok2,s=pcall(eid.call,eid,"ToString()") if ok2 and s then cur_name=tostring(s):lower() end end
    end
  end
  local child=pt:call("get_Child")
  while child do
    local go=child:call("get_GameObject")
    local nxt=child:call("get_Next")
    if go then
      local n=tostring(go:call("get_Name") or ""):lower()
      if n:find("arm") then
        local ok,ds=pcall(go.call,go,"get_DrawSelf")
        if ok and ds==false then
          local addr=go:get_address()
          if not saved_hidden[addr] then
            saved_hidden[addr]={go=go}
            local wt=go:call("get_Transform")
            if wt then pcall(function() wt:call("set_Parent(via.Transform)",nil) end) end
          end
        end
      end
    end
    child=nxt
  end
  local left_go=nil
  local c=pt:call("get_Child")
  while c do
    local go=c:call("get_GameObject")
    if go then
      local wt=go:call("get_Transform")
      local pj=""
      pcall(function() pj=tostring(wt:call("get_ParentJointName") or wt:call("get_ParentJoint") or "") end)
      if pj:find("L_Arm_Hand") then left_go=go break end
    end
    c=c:call("get_Next")
  end
  if left_go and not saved_orig then
    local wt0=left_go:call("get_Transform")
    if wt0 then
      local p=wt0:call("get_LocalPosition")
      local q=wt0:call("get_LocalRotation")
      if p and q then
        saved_orig_pos={x=p.x,y=p.y,z=p.z}
        saved_orig_rot={x=q.x,y=q.y,z=q.z,w=q.w}
      end
    end
    saved_orig=left_go
    local wt=left_go:call("get_Transform")
    if wt then
      pcall(function() wt:call("set_Parent(via.Transform)",photo_t) end)
      pcall(function() wt:call("set_ParentJoint(System.String)","L_Arm_Hand") end)
      if saved_orig_pos and saved_orig_rot then
        pcall(function()
          wt:call("set_LocalPosition", Vector3f.new(saved_orig_pos.x, saved_orig_pos.y, saved_orig_pos.z))
          local qq=wt:call("get_LocalRotation")
          if qq then qq.x,qq.y,qq.z,qq.w=saved_orig_rot.x,saved_orig_rot.y,saved_orig_rot.z,saved_orig_rot.w wt:call("set_LocalRotation",qq) end
        end)
      end
      pcall(function() left_go:call("set_DrawSelf",true) end)
      log.info("[PhotoFix] move left keep pos")
    end
  end
  local kept=0
  local ch=photo_t:call("get_Child")
  while ch do
    local go=ch:call("get_GameObject")
    local nxt=ch:call("get_Next")
    if go then
      local n=tostring(go:call("get_Name") or ""):lower()
      if n:find("arm") then
        if n==cur_name and kept<2 then
          kept=kept+1
          pcall(function() go:call("set_DrawSelf",true) end)
        else
          pcall(function() go:call("set_DrawSelf",false) end)
        end
      end
    end
    ch=nxt
  end
end)
log.info("[PhotoFix] perf-optimized build loaded")
