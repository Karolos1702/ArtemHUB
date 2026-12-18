-- language: Luau | file: arch_v2.lua | runtime: Roblox LocalScript (executor-injected) | target: Roblox client

local players = game:GetService("Players")
local run_service = game:GetService("RunService")
local user_input = game:GetService("UserInputService")
local workspace_svc = game:GetService("Workspace")
local tween_service = game:GetService("TweenService")
local http_service = game:GetService("HttpService")
local lighting = game:GetService("Lighting")
local camera = workspace_svc.CurrentCamera

local lp = players.LocalPlayer
local char = lp.Character or lp.CharacterAdded:Wait()
local humanoid = char:WaitForChild("Humanoid")
local root = char:WaitForChild("HumanoidRootPart")

----------------------------------------------------------------
-- key system — case-insensitive "arch", gates everything below
----------------------------------------------------------------
local KEY = "karolmagrzyba"

local function check_key(input_str)
	return input_str:lower() == KEY
end

----------------------------------------------------------------
-- state
----------------------------------------------------------------
local state = {
	fly = false, noclip = false, speed = false, inf_jump = false, click_tp = false,
	esp_player = false, esp_box = false, esp_skeleton = false, esp_outline = false,
	esp_health = false, esp_distance = false, esp_name = false, esp_tracer = false,
	aimbot = false, spinbot = false, fullbright = false, xray = false,
	anti_afk = false, namehider = false,
	fly_speed = 16,      -- studs/sec, matches Roblox WalkSpeed units directly
	walk_speed = 16,     -- studs/sec, 16 = Roblox default
	hitbox_size = 5,     -- stud cube per side
	fov = 70,
	time_of_day = 14,
	custom_name = "",
	checkpoints = {},    -- { {name=, pos=Vector3, bind=KeyCode}, ... }
}

local DEFAULT_WALKSPEED = 16
local DEFAULT_FOV = 70

local keybinds = {
	fly = Enum.KeyCode.F,
	noclip = Enum.KeyCode.N,
	speed = Enum.KeyCode.X,
	aimbot = Enum.KeyCode.Q,
	inf_jump = Enum.KeyCode.J,
	click_tp = Enum.KeyCode.T,
	spinbot = Enum.KeyCode.R,
	gui_toggle = Enum.KeyCode.RightShift,
}

-- // FILL: server-side anticheat distance/velocity checks will flag fly/speed/noclip regardless of client smoothing — out of scope for a client harness, that's a server-trust problem

----------------------------------------------------------------
-- config persistence (executor fs) — multi-slot
----------------------------------------------------------------
local CONFIG_FOLDER = "Arch"
local CONFIG_SLOTS = 5

local function ensure_folder()
	if makefolder and not isfolder(CONFIG_FOLDER) then
		makefolder(CONFIG_FOLDER)
	end
end

local function slot_path(slot)
	return CONFIG_FOLDER .. "/config_" .. tostring(slot) .. ".json"
end

local function serialize_checkpoints()
	local out = {}
	for _, cp in ipairs(state.checkpoints) do
		table.insert(out, {
			name = cp.name,
			pos = { cp.pos.X, cp.pos.Y, cp.pos.Z },
			bind = cp.bind and cp.bind.Name or nil,
		})
	end
	return out
end

local function deserialize_checkpoints(data)
	local out = {}
	for _, cp in ipairs(data or {}) do
		table.insert(out, {
			name = cp.name,
			pos = Vector3.new(cp.pos[1], cp.pos[2], cp.pos[3]),
			bind = cp.bind and Enum.KeyCode[cp.bind] or nil,
		})
	end
	return out
end

local function save_config(slot)
	if not writefile then return end
	ensure_folder()
	local data = {
		keybinds = {},
		fly_speed = state.fly_speed,
		walk_speed = state.walk_speed,
		hitbox_size = state.hitbox_size,
		fov = state.fov,
		esp_player = state.esp_player, esp_box = state.esp_box, esp_skeleton = state.esp_skeleton,
		esp_outline = state.esp_outline, esp_health = state.esp_health, esp_distance = state.esp_distance,
		esp_name = state.esp_name, esp_tracer = state.esp_tracer,
		checkpoints = serialize_checkpoints(),
	}
	for k, v in pairs(keybinds) do data.keybinds[k] = v.Name end
	local ok, encoded = pcall(http_service.JSONEncode, http_service, data)
	if ok then writefile(slot_path(slot), encoded) end
end

local function load_config(slot)
	if not (readfile and isfile) then return nil end
	if not isfile(slot_path(slot)) then return nil end
	local ok, raw = pcall(readfile, slot_path(slot))
	if not ok then return nil end
	local ok2, decoded = pcall(http_service.JSONDecode, http_service, raw)
	if not ok2 then return nil end
	return decoded
end

local function apply_config(data, refresh_esp_fn)
	if not data then return end
	if data.fly_speed then state.fly_speed = data.fly_speed end
	if data.walk_speed then state.walk_speed = data.walk_speed end
	if data.hitbox_size then state.hitbox_size = data.hitbox_size end
	if data.fov then state.fov = data.fov end
	if data.esp_player ~= nil then state.esp_player = data.esp_player end
	if data.esp_box ~= nil then state.esp_box = data.esp_box end
	if data.esp_skeleton ~= nil then state.esp_skeleton = data.esp_skeleton end
	if data.esp_outline ~= nil then state.esp_outline = data.esp_outline end
	if data.esp_health ~= nil then state.esp_health = data.esp_health end
	if data.esp_distance ~= nil then state.esp_distance = data.esp_distance end
	if data.esp_name ~= nil then state.esp_name = data.esp_name end
	if data.esp_tracer ~= nil then state.esp_tracer = data.esp_tracer end
	if data.checkpoints then state.checkpoints = deserialize_checkpoints(data.checkpoints) end
	if data.keybinds then
		for k, v in pairs(data.keybinds) do
			if Enum.KeyCode[v] then keybinds[k] = Enum.KeyCode[v] end
		end
	end
	if refresh_esp_fn then refresh_esp_fn() end
end

----------------------------------------------------------------
-- fly (direct studs/sec, no scaling)
----------------------------------------------------------------
local fly_conn, fly_bv, fly_bg

local function start_fly()
	fly_bv = Instance.new("BodyVelocity")
	fly_bv.MaxForce = Vector3.new(1, 1, 1) * math.huge
	fly_bv.Velocity = Vector3.zero
	fly_bv.Parent = root

	fly_bg = Instance.new("BodyGyro")
	fly_bg.MaxTorque = Vector3.new(1, 1, 1) * math.huge
	fly_bg.D = 50
	fly_bg.Parent = root

	fly_conn = run_service.RenderStepped:Connect(function()
		local cf = camera.CFrame
		local dir = Vector3.zero

		if user_input:IsKeyDown(Enum.KeyCode.W) then dir += cf.LookVector end
		if user_input:IsKeyDown(Enum.KeyCode.S) then dir -= cf.LookVector end
		if user_input:IsKeyDown(Enum.KeyCode.A) then dir -= cf.RightVector end
		if user_input:IsKeyDown(Enum.KeyCode.D) then dir += cf.RightVector end
		if user_input:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.new(0, 1, 0) end
		if user_input:IsKeyDown(Enum.KeyCode.LeftControl) then dir -= Vector3.new(0, 1, 0) end

		if dir.Magnitude > 0 then dir = dir.Unit end
		-- state.fly_speed is studs/sec directly — BodyVelocity.Velocity is already studs/sec, 1:1
		fly_bv.Velocity = dir * state.fly_speed
		fly_bg.CFrame = cf.Rotation
	end)

	humanoid.PlatformStand = true
end

local function stop_fly()
	if fly_conn then fly_conn:Disconnect(); fly_conn = nil end
	if fly_bv then fly_bv:Destroy(); fly_bv = nil end
	if fly_bg then fly_bg:Destroy(); fly_bg = nil end
	humanoid.PlatformStand = false
end

----------------------------------------------------------------
-- noclip — Stepped re-assert, survives mid-frame part adds + physics flips
----------------------------------------------------------------
local noclip_step_conn, noclip_desc_conn

local function set_char_collision(enabled)
	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") then part.CanCollide = enabled end
	end
end

local function start_noclip()
	noclip_desc_conn = char.DescendantAdded:Connect(function(desc)
		if desc:IsA("BasePart") then desc.CanCollide = false end
	end)
	noclip_step_conn = run_service.Stepped:Connect(function()
		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				part.CanCollide = false
			end
		end
	end)
end

local function stop_noclip()
	if noclip_step_conn then noclip_step_conn:Disconnect(); noclip_step_conn = nil end
	if noclip_desc_conn then noclip_desc_conn:Disconnect(); noclip_desc_conn = nil end
	set_char_collision(true)
end

----------------------------------------------------------------
-- speed — direct WalkSpeed, Roblox's native unit (studs/sec), no remap
----------------------------------------------------------------
local function start_speed()
	humanoid.WalkSpeed = state.walk_speed
end

local function stop_speed()
	humanoid.WalkSpeed = DEFAULT_WALKSPEED
end

----------------------------------------------------------------
-- inf jump
----------------------------------------------------------------
local inf_jump_conn

local function start_inf_jump()
	inf_jump_conn = user_input.JumpRequest:Connect(function()
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
	end)
end

local function stop_inf_jump()
	if inf_jump_conn then inf_jump_conn:Disconnect(); inf_jump_conn = nil end
end

----------------------------------------------------------------
-- click tp
----------------------------------------------------------------
local click_tp_conn

local function do_click_tp(input)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
	local mouse_pos = user_input:GetMouseLocation()
	local view_ray = camera:ViewportPointToRay(mouse_pos.X, mouse_pos.Y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }

	local hit = workspace_svc:Raycast(view_ray.Origin, view_ray.Direction * 1000, params)
	if hit then
		root.CFrame = CFrame.new(hit.Position + Vector3.new(0, 3, 0))
	end
end

local function start_click_tp()
	click_tp_conn = user_input.InputBegan:Connect(do_click_tp)
end

local function stop_click_tp()
	if click_tp_conn then click_tp_conn:Disconnect(); click_tp_conn = nil end
end

----------------------------------------------------------------
-- multi-checkpoint system
----------------------------------------------------------------
local function create_checkpoint(name, override_index)
	if override_index and state.checkpoints[override_index] then
		state.checkpoints[override_index].pos = root.Position
		return override_index
	end
	table.insert(state.checkpoints, { name = name, pos = root.Position, bind = nil })
	return #state.checkpoints
end

local function goto_checkpoint(index)
	local cp = state.checkpoints[index]
	if cp then root.CFrame = CFrame.new(cp.pos) end
end

local function delete_checkpoint(index)
	table.remove(state.checkpoints, index)
end

----------------------------------------------------------------
-- hitbox expander — scales HumanoidRootPart (and optionally other parts) of
-- OTHER players' characters up so they're easier to hit; does nothing to
-- hit detection server-side if the server re-simulates — client-visual/
-- same-client-authority games only
----------------------------------------------------------------
local hitbox_conn
local hitbox_original_sizes = {}

local function apply_hitbox()
	for _, plr in ipairs(players:GetPlayers()) do
		if plr ~= lp and plr.Character then
			local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
			if hrp then
				if not hitbox_original_sizes[hrp] then
					hitbox_original_sizes[hrp] = hrp.Size
				end
				hrp.Size = Vector3.new(state.hitbox_size, state.hitbox_size, state.hitbox_size)
				hrp.Transparency = 1
			end
		end
	end
end

local function start_hitbox()
	apply_hitbox()
	hitbox_conn = players.PlayerAdded:Connect(function(plr)
		plr.CharacterAdded:Connect(function() task.wait(1); apply_hitbox() end)
	end)
end

local function stop_hitbox()
	if hitbox_conn then hitbox_conn:Disconnect(); hitbox_conn = nil end
	for hrp, size in pairs(hitbox_original_sizes) do
		if hrp and hrp.Parent then
			hrp.Size = size
			hrp.Transparency = 1
		end
	end
	hitbox_original_sizes = {}
end

----------------------------------------------------------------
-- time changer
----------------------------------------------------------------
local function apply_time()
	lighting.ClockTime = state.time_of_day
end

----------------------------------------------------------------
-- fullbright
----------------------------------------------------------------
local fullbright_saved

local function start_fullbright()
	fullbright_saved = {
		brightness = lighting.Brightness,
		ambient = lighting.Ambient,
		outdoor_ambient = lighting.OutdoorAmbient,
		clock_time = lighting.ClockTime,
		fog_end = lighting.FogEnd,
		global_shadows = lighting.GlobalShadows,
	}
	lighting.Brightness = 2
	lighting.Ambient = Color3.new(1, 1, 1)
	lighting.OutdoorAmbient = Color3.new(1, 1, 1)
	lighting.FogEnd = 100000
	lighting.GlobalShadows = false
end

local function stop_fullbright()
	if not fullbright_saved then return end
	lighting.Brightness = fullbright_saved.brightness
	lighting.Ambient = fullbright_saved.ambient
	lighting.OutdoorAmbient = fullbright_saved.outdoor_ambient
	lighting.FogEnd = fullbright_saved.fog_end
	lighting.GlobalShadows = fullbright_saved.global_shadows
end

----------------------------------------------------------------
-- xray — make non-essential world parts semi-transparent
----------------------------------------------------------------
local xray_originals = {}

local function start_xray()
	for _, inst in ipairs(workspace_svc:GetDescendants()) do
		if inst:IsA("BasePart") and inst.Transparency < 0.6 and not inst:IsDescendantOf(char) then
			local is_player_part = false
			for _, plr in ipairs(players:GetPlayers()) do
				if plr.Character and inst:IsDescendantOf(plr.Character) then is_player_part = true break end
			end
			if not is_player_part then
				xray_originals[inst] = inst.Transparency
				inst.Transparency = 0.85
			end
		end
	end
end

local function stop_xray()
	for inst, t in pairs(xray_originals) do
		if inst and inst.Parent then inst.Transparency = t end
	end
	xray_originals = {}
end

----------------------------------------------------------------
-- anti-afk
----------------------------------------------------------------
local anti_afk_conn

local function start_anti_afk()
	anti_afk_conn = lp.Idled:Connect(function()
		local vk = game:GetService("VirtualUser")
		vk:CaptureController()
		vk:ClickButton2(Vector2.new())
	end)
end

local function stop_anti_afk()
	if anti_afk_conn then anti_afk_conn:Disconnect(); anti_afk_conn = nil end
end

----------------------------------------------------------------
-- spinbot
----------------------------------------------------------------
local spinbot_conn

local function start_spinbot()
	spinbot_conn = run_service.RenderStepped:Connect(function(dt)
		root.CFrame = root.CFrame * CFrame.Angles(0, math.rad(360 * dt * 2), 0)
	end)
end

local function stop_spinbot()
	if spinbot_conn then spinbot_conn:Disconnect(); spinbot_conn = nil end
end

----------------------------------------------------------------
-- fov
----------------------------------------------------------------
local function apply_fov()
	camera.FieldOfView = state.fov
end

----------------------------------------------------------------
-- namehider / namechanger (own nametag/displayname locally — client-only,
-- does not change what other clients see)
----------------------------------------------------------------
local function apply_name_display()
	local head = char:FindFirstChild("Head")
	local billboard = head and head:FindFirstChild("ArchNameOverride")
	if state.namehider then
		if head then
			for _, inst in ipairs(head:GetChildren()) do
				if inst:IsA("BillboardGui") and inst.Name ~= "ArchNameOverride" then inst.Enabled = false end
			end
		end
	end
	if state.custom_name ~= "" and head then
		if not billboard then
			billboard = Instance.new("BillboardGui")
			billboard.Name = "ArchNameOverride"
			billboard.Size = UDim2.new(0, 120, 0, 24)
			billboard.StudsOffset = Vector3.new(0, 2.6, 0)
			billboard.Adornee = head
			billboard.Parent = head
			local lbl = Instance.new("TextLabel")
			lbl.Size = UDim2.new(1, 0, 1, 0)
			lbl.BackgroundTransparency = 1
			lbl.Font = Enum.Font.GothamBold
			lbl.TextSize = 14
			lbl.TextColor3 = Color3.fromRGB(140, 255, 225)
			lbl.TextStrokeTransparency = 0
			lbl.Parent = billboard
		end
		billboard.Enabled = true
		billboard:FindFirstChildOfClass("TextLabel").Text = state.custom_name
	elseif billboard then
		billboard.Enabled = false
	end
end

----------------------------------------------------------------
-- esp (box via Highlight, skeleton via bone-to-bone beams, outline, hp bar,
-- distance, name, tracer from CENTER OF SCREEN — i.e. where the camera is
-- looking from, not from the bottom of the viewport)
----------------------------------------------------------------
local esp_cache = {}

local SKELETON_PAIRS = {
	{"Head", "UpperTorso"}, {"Head", "Torso"},
	{"UpperTorso", "LowerTorso"},
	{"UpperTorso", "LeftUpperArm"}, {"LeftUpperArm", "LeftLowerArm"}, {"LeftLowerArm", "LeftHand"},
	{"UpperTorso", "RightUpperArm"}, {"RightUpperArm", "RightLowerArm"}, {"RightLowerArm", "RightHand"},
	{"LowerTorso", "LeftUpperLeg"}, {"LeftUpperLeg", "LeftLowerLeg"}, {"LeftLowerLeg", "LeftFoot"},
	{"LowerTorso", "RightUpperLeg"}, {"RightUpperLeg", "RightLowerLeg"}, {"RightLowerLeg", "RightFoot"},
	-- R6 fallback
	{"Torso", "Left Arm"}, {"Torso", "Right Arm"}, {"Torso", "Left Leg"}, {"Torso", "Right Leg"},
}

local function make_esp(plr)
	if plr == lp then return end
	local entry = { conns = {}, skeleton_lines = {} }

	local function clear_skeleton()
		for _, ln in pairs(entry.skeleton_lines) do ln:Remove() end
		entry.skeleton_lines = {}
	end

	local function attach(c)
		if entry.highlight then entry.highlight:Destroy() end
		if entry.bb then entry.bb:Destroy() end
		if entry.tracer_conn then entry.tracer_conn:Disconnect() end
		clear_skeleton()

		local hrp = c:WaitForChild("HumanoidRootPart", 5)
		local hum = c:FindFirstChildOfClass("Humanoid") or c:WaitForChild("Humanoid", 5)
		if not hrp then return end

		local highlight = Instance.new("Highlight")
		highlight.Name = "esp_highlight"
		highlight.Adornee = c
		highlight.FillColor = Color3.fromRGB(70, 220, 190)
		highlight.FillTransparency = 1
		highlight.OutlineColor = Color3.fromRGB(140, 255, 225)
		highlight.OutlineTransparency = 1
		highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		highlight.Parent = c
		entry.highlight = highlight

		local bb = Instance.new("BillboardGui")
		bb.Name = "esp_label"
		bb.Adornee = hrp
		bb.Size = UDim2.new(0, 180, 0, 66)
		bb.StudsOffset = Vector3.new(0, 3.6, 0)
		bb.AlwaysOnTop = true
		bb.Parent = workspace_svc

		local layout = Instance.new("UIListLayout")
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, 2)
		layout.Parent = bb

		local name_lbl = Instance.new("TextLabel")
		name_lbl.Size = UDim2.new(1, 0, 0, 16)
		name_lbl.BackgroundTransparency = 1
		name_lbl.TextColor3 = Color3.fromRGB(140, 255, 225)
		name_lbl.TextStrokeTransparency = 0
		name_lbl.Font = Enum.Font.GothamBold
		name_lbl.TextSize = 13
		name_lbl.Text = plr.Name
		name_lbl.LayoutOrder = 1
		name_lbl.Parent = bb

		local info_lbl = Instance.new("TextLabel")
		info_lbl.Size = UDim2.new(1, 0, 0, 14)
		info_lbl.BackgroundTransparency = 1
		info_lbl.TextColor3 = Color3.fromRGB(220, 255, 248)
		info_lbl.TextStrokeTransparency = 0
		info_lbl.Font = Enum.Font.Gotham
		info_lbl.TextSize = 11
		info_lbl.LayoutOrder = 2
		info_lbl.Parent = bb

		local hp_track = Instance.new("Frame")
		hp_track.Size = UDim2.new(1, -10, 0, 6)
		hp_track.Position = UDim2.new(0, 5, 0, 0)
		hp_track.BackgroundColor3 = Color3.fromRGB(30, 30, 34)
		hp_track.BorderSizePixel = 0
		hp_track.LayoutOrder = 3
		hp_track.Parent = bb
		local hp_corner = Instance.new("UICorner")
		hp_corner.CornerRadius = UDim.new(0, 3)
		hp_corner.Parent = hp_track

		local hp_fill = Instance.new("Frame")
		hp_fill.Size = UDim2.new(1, 0, 1, 0)
		hp_fill.BackgroundColor3 = Color3.fromRGB(70, 220, 130)
		hp_fill.BorderSizePixel = 0
		hp_fill.Parent = hp_track
		local hp_fill_corner = Instance.new("UICorner")
		hp_fill_corner.CornerRadius = UDim.new(0, 3)
		hp_fill_corner.Parent = hp_fill

		entry.bb = bb
		entry.name_lbl = name_lbl
		entry.info_lbl = info_lbl
		entry.hp_track = hp_track
		entry.hp_fill = hp_fill
		entry.hum = hum
		entry.hrp = hrp
		entry.char = c

		entry.tracer_conn = run_service.RenderStepped:Connect(function()
			if not (entry.hrp and entry.hrp.Parent) then return end

			entry.name_lbl.Visible = state.esp_name
			entry.hp_track.Visible = state.esp_health and entry.hum ~= nil
			if entry.hum then
				local pct = math.clamp(entry.hum.Health / math.max(entry.hum.MaxHealth, 1), 0, 1)
				entry.hp_fill.Size = UDim2.new(pct, 0, 1, 0)
				entry.hp_fill.BackgroundColor3 = Color3.fromRGB(255 * (1 - pct) + 70 * pct, 220, 190 * (1 - pct) + 130 * pct)
			end

			local info_text = ""
			if state.esp_distance then
				local dist = (entry.hrp.Position - root.Position).Magnitude
				info_text = math.floor(dist) .. "m"
			end
			entry.info_lbl.Text = info_text
			entry.info_lbl.Visible = info_text ~= ""

			entry.highlight.FillTransparency = state.esp_box and 0.75 or 1
			entry.highlight.OutlineTransparency = state.esp_outline and 0 or 1

			if state.esp_skeleton and entry.char then
				local idx = 0
				for _, pair_names in ipairs(SKELETON_PAIRS) do
					local p1 = entry.char:FindFirstChild(pair_names[1])
					local p2 = entry.char:FindFirstChild(pair_names[2])
					if p1 and p2 then
						idx += 1
						local ln = entry.skeleton_lines[idx]
						if not ln then
							ln = Drawing.new("Line")
							ln.Color = Color3.fromRGB(140, 255, 225)
							ln.Thickness = 1.2
							ln.Transparency = 0.9
							entry.skeleton_lines[idx] = ln
						end
						local s1, v1 = camera:WorldToViewportPoint(p1.Position)
						local s2, v2 = camera:WorldToViewportPoint(p2.Position)
						if v1 and v2 then
							ln.Visible = true
							ln.From = Vector2.new(s1.X, s1.Y)
							ln.To = Vector2.new(s2.X, s2.Y)
						else
							ln.Visible = false
						end
					end
				end
				for i = idx + 1, #entry.skeleton_lines do
					entry.skeleton_lines[i].Visible = false
				end
			else
				for _, ln in pairs(entry.skeleton_lines) do ln.Visible = false end
			end

			if state.esp_tracer then
				if not entry.tracer_line then
					entry.tracer_line = Drawing.new("Line")
					entry.tracer_line.Color = Color3.fromRGB(70, 220, 190)
					entry.tracer_line.Thickness = 1.4
					entry.tracer_line.Transparency = 0.85
				end
				local screen_pos, on_screen = camera:WorldToViewportPoint(entry.hrp.Position)
				if on_screen then
					entry.tracer_line.Visible = true
					-- origin = screen center (eye line), NOT viewport bottom
					entry.tracer_line.From = Vector2.new(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
					entry.tracer_line.To = Vector2.new(screen_pos.X, screen_pos.Y)
				else
					entry.tracer_line.Visible = false
				end
			elseif entry.tracer_line then
				entry.tracer_line.Visible = false
			end
		end)
	end

	if plr.Character then attach(plr.Character) end
	table.insert(entry.conns, plr.CharacterAdded:Connect(attach))
	esp_cache[plr] = entry
end

local function clear_esp(plr)
	local entry = esp_cache[plr]
	if not entry then return end
	for _, c in ipairs(entry.conns) do c:Disconnect() end
	if entry.tracer_conn then entry.tracer_conn:Disconnect() end
	if entry.tracer_line then entry.tracer_line:Remove() end
	for _, ln in pairs(entry.skeleton_lines) do ln:Remove() end
	if entry.highlight then entry.highlight:Destroy() end
	if entry.bb then entry.bb:Destroy() end
	esp_cache[plr] = nil
end

local esp_add_conn, esp_remove_conn
local esp_active = false

local function refresh_esp_active()
	local should_be_active = state.esp_player or state.esp_box or state.esp_skeleton or state.esp_outline
		or state.esp_health or state.esp_distance or state.esp_name or state.esp_tracer
	if should_be_active and not esp_active then
		esp_active = true
		for _, plr in ipairs(players:GetPlayers()) do make_esp(plr) end
		esp_add_conn = players.PlayerAdded:Connect(make_esp)
		esp_remove_conn = players.PlayerRemoving:Connect(clear_esp)
	elseif not should_be_active and esp_active then
		esp_active = false
		if esp_add_conn then esp_add_conn:Disconnect() end
		if esp_remove_conn then esp_remove_conn:Disconnect() end
		for plr in pairs(esp_cache) do clear_esp(plr) end
	end
end

----------------------------------------------------------------
-- aimbot
----------------------------------------------------------------
local aimbot_conn

local function get_target()
	local best, best_dist = nil, math.huge
	local view_center = camera.ViewportSize / 2

	for _, plr in ipairs(players:GetPlayers()) do
		if plr ~= lp and plr.Character then
			local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
			local hum = plr.Character:FindFirstChild("Humanoid")
			if hrp and hum and hum.Health > 0 then
				local head = plr.Character:FindFirstChild("Head") or hrp
				local screen_pos, on_screen = camera:WorldToViewportPoint(head.Position)
				if on_screen then
					local dist = (Vector2.new(screen_pos.X, screen_pos.Y) - view_center).Magnitude
					if dist < best_dist then
						local origin = camera.CFrame.Position
						local dir = (head.Position - origin)
						local params = RaycastParams.new()
						params.FilterType = Enum.RaycastFilterType.Exclude
						params.FilterDescendantsInstances = { char }
						local hit = workspace_svc:Raycast(origin, dir, params)
						if not hit or hit.Instance:IsDescendantOf(plr.Character) then
							best, best_dist = head, dist
						end
					end
				end
			end
		end
	end
	return best
end

local function start_aimbot()
	aimbot_conn = run_service.RenderStepped:Connect(function()
		local target = get_target()
		if target then
			camera.CFrame = CFrame.new(camera.CFrame.Position, target.Position)
		end
	end)
end

local function stop_aimbot()
	if aimbot_conn then aimbot_conn:Disconnect(); aimbot_conn = nil end
end

----------------------------------------------------------------
-- teleport / fling
----------------------------------------------------------------
local function get_player_by_partial_name(query)
	query = query:lower()
	for _, plr in ipairs(players:GetPlayers()) do
		if plr.Name:lower():find(query, 1, true) or plr.DisplayName:lower():find(query, 1, true) then
			return plr
		end
	end
	return nil
end

local function teleport_to(plr)
	local target_hrp = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
	if target_hrp then
		root.CFrame = target_hrp.CFrame * CFrame.new(0, 0, 3)
	end
end

local function fling_self_into(plr)
	local target_hrp = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
	if not target_hrp then return end

	root.CFrame = target_hrp.CFrame * CFrame.new(0, 0, 2)
	local bv = Instance.new("BodyVelocity")
	bv.MaxForce = Vector3.new(1, 1, 1) * math.huge
	bv.Velocity = Vector3.new(math.random(-50, 50), 600, math.random(-50, 50)) * 10
	bv.Parent = root
	task.delay(0.25, function() bv:Destroy() end)
end

local function fling_all()
	for _, plr in ipairs(players:GetPlayers()) do
		if plr ~= lp then fling_self_into(plr) end
	end
end

----------------------------------------------------------------
-- respawn re-hook
----------------------------------------------------------------
lp.CharacterAdded:Connect(function(new_char)
	char = new_char
	humanoid = char:WaitForChild("Humanoid")
	root = char:WaitForChild("HumanoidRootPart")
	if state.fly then stop_fly(); start_fly() end
	if state.noclip then stop_noclip(); start_noclip() end
	if state.inf_jump then stop_inf_jump(); start_inf_jump() end
	if state.spinbot then stop_spinbot(); start_spinbot() end
	if state.speed then start_speed() else stop_speed() end
	apply_name_display()
end)

stop_speed()

----------------------------------------------------------------
-- gui — theme (dark + green accent, icon sidebar styled off reference)
----------------------------------------------------------------
local theme = {
	bg = Color3.fromRGB(16, 18, 20),
	panel = Color3.fromRGB(22, 25, 28),
	panel_alt = Color3.fromRGB(27, 31, 34),
	accent = Color3.fromRGB(90, 200, 150),
	accent_dim = Color3.fromRGB(35, 75, 60),
	text = Color3.fromRGB(230, 235, 233),
	subtext = Color3.fromRGB(130, 140, 136),
	stroke = Color3.fromRGB(38, 42, 45),
	on = Color3.fromRGB(90, 200, 150),
	off = Color3.fromRGB(40, 44, 47),
	danger = Color3.fromRGB(225, 90, 100),
}

local function corner(inst, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = inst
	return c
end

local function stroke(inst, color, thickness)
	local s = Instance.new("UIStroke")
	s.Color = color or theme.stroke
	s.Thickness = thickness or 1
	s.Parent = inst
	return s
end

local function tween(inst, props, dur)
	tween_service:Create(inst, TweenInfo.new(dur or 0.15, Enum.EasingStyle.Quad), props):Play()
end

local gui_holder = (gethui and gethui() or lp:WaitForChild("PlayerGui"))

----------------------------------------------------------------
-- key system gate — blocks everything until "arch" (any case) entered
----------------------------------------------------------------
local key_gui = Instance.new("ScreenGui")
key_gui.Name = "ArchKeyGui"
key_gui.ResetOnSpawn = false
key_gui.DisplayOrder = 1000
key_gui.Parent = gui_holder

local key_frame = Instance.new("Frame")
key_frame.Size = UDim2.new(0, 320, 0, 180)
key_frame.Position = UDim2.new(0.5, -160, 0.5, -90)
key_frame.BackgroundColor3 = theme.bg
key_frame.Parent = key_gui
corner(key_frame, 14)
stroke(key_frame, theme.stroke, 1)

local key_title = Instance.new("TextLabel")
key_title.Size = UDim2.new(1, 0, 0, 40)
key_title.Position = UDim2.new(0, 0, 0, 20)
key_title.BackgroundTransparency = 1
key_title.Text = "ARCH"
key_title.TextColor3 = theme.accent
key_title.Font = Enum.Font.GothamBlack
key_title.TextSize = 24
key_title.Parent = key_frame

local key_sub = Instance.new("TextLabel")
key_sub.Size = UDim2.new(1, -40, 0, 20)
key_sub.Position = UDim2.new(0, 20, 0, 58)
key_sub.BackgroundTransparency = 1
key_sub.Text = "enter key to continue"
key_sub.TextColor3 = theme.subtext
key_sub.Font = Enum.Font.Gotham
key_sub.TextSize = 12
key_sub.Parent = key_frame

local key_box = Instance.new("TextBox")
key_box.Size = UDim2.new(1, -40, 0, 36)
key_box.Position = UDim2.new(0, 20, 0, 84)
key_box.BackgroundColor3 = theme.off
key_box.PlaceholderText = "key..."
key_box.PlaceholderColor3 = theme.subtext
key_box.Text = ""
key_box.TextColor3 = theme.text
key_box.Font = Enum.Font.Gotham
key_box.TextSize = 13
key_box.ClearTextOnFocus = false
key_box.Parent = key_frame
corner(key_box, 8)
stroke(key_box, theme.stroke, 1)

local key_submit = Instance.new("TextButton")
key_submit.Size = UDim2.new(1, -40, 0, 32)
key_submit.Position = UDim2.new(0, 20, 0, 130)
key_submit.BackgroundColor3 = theme.accent_dim
key_submit.Text = "submit"
key_submit.TextColor3 = theme.text
key_submit.Font = Enum.Font.GothamBold
key_submit.TextSize = 13
key_submit.AutoButtonColor = false
key_submit.Parent = key_frame
corner(key_submit, 8)

local main -- forward decl, built after key accepted

local function build_main_gui()
	main = Instance.new("Frame")
	main.Size = UDim2.new(0, 680, 0, 460)
	main.Position = UDim2.new(0.5, -340, 0.5, -230)
	main.BackgroundColor3 = theme.bg
	main.ClipsDescendants = true
	main.Active = true
	main.Parent = gui_holder
	corner(main, 14)
	stroke(main, theme.stroke, 1)

	----------------------------------------------------------------
	-- titlebar
	----------------------------------------------------------------
	local titlebar = Instance.new("Frame")
	titlebar.Size = UDim2.new(1, 0, 0, 56)
	titlebar.BackgroundColor3 = theme.panel
	titlebar.Parent = main
	corner(titlebar, 14)

	local title_fix = Instance.new("Frame")
	title_fix.Size = UDim2.new(1, 0, 0, 16)
	title_fix.Position = UDim2.new(0, 0, 1, -16)
	title_fix.BackgroundColor3 = theme.panel
	title_fix.BorderSizePixel = 0
	title_fix.Parent = titlebar

	local logo_badge = Instance.new("Frame")
	logo_badge.Size = UDim2.new(0, 36, 0, 36)
	logo_badge.Position = UDim2.new(0, 14, 0.5, -18)
	logo_badge.BackgroundColor3 = theme.accent_dim
	logo_badge.Parent = titlebar
	corner(logo_badge, 10)

	local logo_letter = Instance.new("TextLabel")
	logo_letter.Size = UDim2.new(1, 0, 1, 0)
	logo_letter.BackgroundTransparency = 1
	logo_letter.Text = "A"
	logo_letter.TextColor3 = theme.accent
	logo_letter.Font = Enum.Font.GothamBlack
	logo_letter.TextSize = 18
	logo_letter.Parent = logo_badge

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(0, 200, 0, 20)
	title.Position = UDim2.new(0, 60, 0, 10)
	title.BackgroundTransparency = 1
	title.Text = "Arch"
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = theme.text
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.Parent = titlebar

	local subtitle = Instance.new("TextLabel")
	subtitle.Size = UDim2.new(0, 200, 0, 16)
	subtitle.Position = UDim2.new(0, 60, 0, 28)
	subtitle.BackgroundTransparency = 1
	subtitle.Text = "control panel"
	subtitle.TextXAlignment = Enum.TextXAlignment.Left
	subtitle.TextColor3 = theme.subtext
	subtitle.Font = Enum.Font.Gotham
	subtitle.TextSize = 11
	subtitle.Parent = titlebar

	local stats_lbl = Instance.new("TextLabel")
	stats_lbl.Size = UDim2.new(0, 160, 1, 0)
	stats_lbl.Position = UDim2.new(1, -300, 0, 0)
	stats_lbl.BackgroundTransparency = 1
	stats_lbl.Text = "-- fps - " .. #players:GetPlayers() .. " players"
	stats_lbl.TextColor3 = theme.subtext
	stats_lbl.Font = Enum.Font.Gotham
	stats_lbl.TextSize = 11
	stats_lbl.TextXAlignment = Enum.TextXAlignment.Right
	stats_lbl.Parent = titlebar

	do
		local frames, last = 0, os.clock()
		run_service.RenderStepped:Connect(function()
			frames += 1
			local now = os.clock()
			if now - last >= 1 then
				stats_lbl.Text = frames .. " fps - " .. #players:GetPlayers() .. " players"
				frames = 0
				last = now
			end
		end)
	end

	local capturing_for = nil

	local hint_btn = Instance.new("TextButton")
	hint_btn.Size = UDim2.new(0, 110, 0, 24)
	hint_btn.Position = UDim2.new(1, -124, 0.5, -12)
	hint_btn.BackgroundColor3 = theme.off
	hint_btn.Text = "menu: " .. keybinds.gui_toggle.Name
	hint_btn.TextColor3 = theme.subtext
	hint_btn.Font = Enum.Font.GothamMedium
	hint_btn.TextSize = 11
	hint_btn.AutoButtonColor = false
	hint_btn.Parent = titlebar
	corner(hint_btn, 6)
	stroke(hint_btn, theme.stroke, 1)

	hint_btn.MouseButton1Click:Connect(function()
		capturing_for = "gui_toggle"
		hint_btn.Text = "..."
		hint_btn.TextColor3 = theme.accent
	end)

	----------------------------------------------------------------
	-- icon sidebar
	----------------------------------------------------------------
	local sidebar = Instance.new("Frame")
	sidebar.Size = UDim2.new(0, 150, 1, -68)
	sidebar.Position = UDim2.new(0, 10, 0, 62)
	sidebar.BackgroundColor3 = theme.panel
	sidebar.Parent = main
	corner(sidebar, 12)
	stroke(sidebar, theme.stroke, 1)

	local sidebar_layout = Instance.new("UIListLayout")
	sidebar_layout.Padding = UDim.new(0, 6)
	sidebar_layout.SortOrder = Enum.SortOrder.LayoutOrder
	sidebar_layout.Parent = sidebar

	local sidebar_pad = Instance.new("UIPadding")
	sidebar_pad.PaddingTop = UDim.new(0, 10)
	sidebar_pad.PaddingLeft = UDim.new(0, 8)
	sidebar_pad.PaddingRight = UDim.new(0, 8)
	sidebar_pad.Parent = sidebar

	local content = Instance.new("Frame")
	content.Size = UDim2.new(1, -184, 1, -68)
	content.Position = UDim2.new(0, 170, 0, 62)
	content.BackgroundColor3 = theme.panel
	content.Parent = main
	corner(content, 12)
	stroke(content, theme.stroke, 1)

	local tab_pages = {}
	local tab_buttons = {}
	local tab_button_parts = {} -- side table: name -> {icon=, lbl=} since Instances can't take custom fields

	local function select_tab(name)
		for n, page in pairs(tab_pages) do page.Visible = (n == name) end
		for n, btn in pairs(tab_buttons) do
			local active = (n == name)
			tween(btn, { BackgroundColor3 = active and theme.accent_dim or theme.off }, 0.12)
			local parts = tab_button_parts[n]
			parts.lbl.TextColor3 = active and theme.accent or theme.subtext
			parts.icon.TextColor3 = active and theme.accent or theme.subtext
		end
	end

	local function make_tab_button(order, name, icon_glyph)
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, 0, 0, 36)
		btn.BackgroundColor3 = theme.off
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.LayoutOrder = order
		btn.Parent = sidebar
		corner(btn, 8)

		local icon = Instance.new("TextLabel")
		icon.Name = "icon"
		icon.Size = UDim2.new(0, 22, 1, 0)
		icon.Position = UDim2.new(0, 10, 0, 0)
		icon.BackgroundTransparency = 1
		icon.Text = icon_glyph
		icon.TextColor3 = theme.subtext
		icon.Font = Enum.Font.GothamBold
		icon.TextSize = 15
		icon.Parent = btn

		local lbl = Instance.new("TextLabel")
		lbl.Name = "lbl"
		lbl.Size = UDim2.new(1, -44, 1, 0)
		lbl.Position = UDim2.new(0, 38, 0, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = name
		lbl.TextColor3 = theme.subtext
		lbl.Font = Enum.Font.GothamMedium
		lbl.TextSize = 13
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.Parent = btn

		btn.MouseButton1Click:Connect(function() select_tab(name) end)
		tab_buttons[name] = btn
		tab_button_parts[name] = { icon = icon, lbl = lbl }

		local page = Instance.new("ScrollingFrame")
		page.Size = UDim2.new(1, -24, 1, -24)
		page.Position = UDim2.new(0, 12, 0, 12)
		page.BackgroundTransparency = 1
		page.BorderSizePixel = 0
		page.ScrollBarThickness = 4
		page.ScrollBarImageColor3 = theme.accent
		page.CanvasSize = UDim2.new(0, 0, 0, 0)
		page.AutomaticCanvasSize = Enum.AutomaticSize.Y
		page.Visible = false
		page.Parent = content

		local page_layout = Instance.new("UIListLayout")
		page_layout.Padding = UDim.new(0, 10)
		page_layout.SortOrder = Enum.SortOrder.LayoutOrder
		page_layout.Parent = page

		tab_pages[name] = page
		return page
	end

	local page_movement = make_tab_button(1, "movement", "\u{25B2}")
	local page_combat = make_tab_button(2, "combat", "\u{2726}")
	local page_visual = make_tab_button(3, "visual", "\u{25C9}")
	local page_misc = make_tab_button(4, "misc", "\u{2699}")
	local page_settings = make_tab_button(5, "settings", "\u{2261}")

	----------------------------------------------------------------
	-- row builders
	----------------------------------------------------------------
	local module_rows = {}

	local function section_header(parent, order, text)
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(1, 0, 0, 20)
		lbl.BackgroundTransparency = 1
		lbl.Text = text
		lbl.TextColor3 = theme.subtext
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 11
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.LayoutOrder = order
		lbl.Parent = parent
		return lbl
	end

	local function build_toggle_row(parent, order, label_text, module_key, toggle_apply, initial)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 44)
		row.BackgroundColor3 = theme.panel_alt
		row.LayoutOrder = order
		row.Parent = parent
		corner(row, 10)
		stroke(row, theme.stroke, 1)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, -140, 1, 0)
		label.Position = UDim2.new(0, 14, 0, 0)
		label.BackgroundTransparency = 1
		label.Text = label_text
		label.TextColor3 = theme.text
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = row

		local bind_btn
		if module_key and keybinds[module_key] then
			bind_btn = Instance.new("TextButton")
			bind_btn.Size = UDim2.new(0, 56, 0, 24)
			bind_btn.Position = UDim2.new(1, -106, 0.5, -12)
			bind_btn.BackgroundColor3 = theme.off
			bind_btn.Text = keybinds[module_key].Name
			bind_btn.TextColor3 = theme.subtext
			bind_btn.Font = Enum.Font.GothamBold
			bind_btn.TextSize = 11
			bind_btn.AutoButtonColor = false
			bind_btn.Parent = row
			corner(bind_btn, 6)
			stroke(bind_btn, theme.stroke, 1)
			bind_btn.MouseButton1Click:Connect(function()
				capturing_for = module_key
				bind_btn.Text = "..."
				bind_btn.TextColor3 = theme.accent
			end)
		end

		local pill = Instance.new("TextButton")
		pill.Size = UDim2.new(0, 44, 0, 24)
		pill.Position = UDim2.new(1, -50, 0.5, -12)
		pill.BackgroundColor3 = theme.off
		pill.Text = ""
		pill.AutoButtonColor = false
		pill.Parent = row
		corner(pill, 12)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.new(0, 18, 0, 18)
		knob.Position = UDim2.new(0, 3, 0.5, -9)
		knob.BackgroundColor3 = theme.subtext
		knob.Parent = pill
		corner(knob, 9)

		local on = false
		local function set(val, fire)
			on = val
			tween(pill, { BackgroundColor3 = on and theme.on or theme.off }, 0.12)
			tween(knob, { Position = on and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9), BackgroundColor3 = on and Color3.fromRGB(255,255,255) or theme.subtext }, 0.12)
			if fire ~= false then toggle_apply(on) end
		end
		pill.MouseButton1Click:Connect(function() set(not on) end)
		if initial then set(true) end

		if module_key then
			module_rows[module_key] = { set = set, get = function() return on end, bind_btn = bind_btn }
		end

		return row, set
	end

	local function build_slider_row(parent, order, label_text, min_v, max_v, initial, apply)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 44)
		row.BackgroundColor3 = theme.panel_alt
		row.LayoutOrder = order
		row.Parent = parent
		corner(row, 10)
		stroke(row, theme.stroke, 1)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(0, 100, 1, 0)
		label.Position = UDim2.new(0, 14, 0, 0)
		label.BackgroundTransparency = 1
		label.Text = label_text
		label.TextColor3 = theme.text
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = row

		local track = Instance.new("Frame")
		track.Size = UDim2.new(1, -230, 0, 6)
		track.Position = UDim2.new(0, 118, 0.5, -3)
		track.BackgroundColor3 = theme.off
		track.Parent = row
		corner(track, 3)

		local fill = Instance.new("Frame")
		fill.BackgroundColor3 = theme.accent
		fill.BorderSizePixel = 0
		fill.Parent = track
		corner(fill, 3)

		local init_alpha = (initial - min_v) / (max_v - min_v)
		fill.Size = UDim2.new(init_alpha, 0, 1, 0)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.new(0, 14, 0, 14)
		knob.AnchorPoint = Vector2.new(0.5, 0.5)
		knob.Position = UDim2.new(init_alpha, 0, 0.5, 0)
		knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		knob.Parent = track
		corner(knob, 7)

		local value_lbl = Instance.new("TextLabel")
		value_lbl.Size = UDim2.new(0, 56, 1, 0)
		value_lbl.Position = UDim2.new(1, -52, 0, 0)
		value_lbl.BackgroundTransparency = 1
		value_lbl.Text = tostring(initial)
		value_lbl.TextColor3 = theme.accent
		value_lbl.Font = Enum.Font.GothamBold
		value_lbl.TextSize = 12
		value_lbl.TextXAlignment = Enum.TextXAlignment.Right
		value_lbl.Parent = row

		local dragging = false
		local function set_from_alpha(alpha)
			alpha = math.clamp(alpha, 0, 1)
			local val = math.floor(min_v + (max_v - min_v) * alpha)
			fill.Size = UDim2.new(alpha, 0, 1, 0)
			knob.Position = UDim2.new(alpha, 0, 0.5, 0)
			value_lbl.Text = tostring(val)
			apply(val)
			return val
		end

		track.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				set_from_alpha((input.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X)
			end
		end)
		user_input.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				set_from_alpha((input.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X)
			end
		end)
		user_input.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end)

		return row, set_from_alpha
	end

	local function build_button_row(parent, order, label_text, button_text, callback)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 44)
		row.BackgroundColor3 = theme.panel_alt
		row.LayoutOrder = order
		row.Parent = parent
		corner(row, 10)
		stroke(row, theme.stroke, 1)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, -140, 1, 0)
		label.Position = UDim2.new(0, 14, 0, 0)
		label.BackgroundTransparency = 1
		label.Text = label_text
		label.TextColor3 = theme.text
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = row

		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(0, 110, 0, 26)
		btn.Position = UDim2.new(1, -124, 0.5, -13)
		btn.BackgroundColor3 = theme.accent_dim
		btn.Text = button_text
		btn.TextColor3 = theme.text
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 12
		btn.AutoButtonColor = false
		btn.Parent = row
		corner(btn, 7)
		btn.MouseButton1Click:Connect(callback)

		return row, btn
	end

	local function build_textbox_row(parent, order, label_text, placeholder, on_submit)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 44)
		row.BackgroundColor3 = theme.panel_alt
		row.LayoutOrder = order
		row.Parent = parent
		corner(row, 10)
		stroke(row, theme.stroke, 1)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(0, 90, 1, 0)
		label.Position = UDim2.new(0, 14, 0, 0)
		label.BackgroundTransparency = 1
		label.Text = label_text
		label.TextColor3 = theme.text
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = row

		local box = Instance.new("TextBox")
		box.Size = UDim2.new(1, -220, 0, 26)
		box.Position = UDim2.new(0, 108, 0.5, -13)
		box.BackgroundColor3 = theme.off
		box.PlaceholderText = placeholder
		box.PlaceholderColor3 = theme.subtext
		box.Text = ""
		box.TextColor3 = theme.text
		box.Font = Enum.Font.Gotham
		box.TextSize = 12
		box.ClearTextOnFocus = false
		box.Parent = row
		corner(box, 6)
		stroke(box, theme.stroke, 1)

		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(0, 90, 0, 26)
		btn.Position = UDim2.new(1, -104, 0.5, -13)
		btn.BackgroundColor3 = theme.accent_dim
		btn.Text = "apply"
		btn.TextColor3 = theme.text
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 12
		btn.AutoButtonColor = false
		btn.Parent = row
		corner(btn, 7)
		btn.MouseButton1Click:Connect(function() on_submit(box.Text) end)

		return row, box
	end

	----------------------------------------------------------------
	-- movement tab
	----------------------------------------------------------------
	section_header(page_movement, 1, "FLIGHT")
	build_toggle_row(page_movement, 2, "fly", "fly", function(on)
		state.fly = on
		if on then start_fly() else stop_fly() end
	end)
	build_slider_row(page_movement, 3, "fly speed", 1, 1000, state.fly_speed, function(v)
		state.fly_speed = v
	end)

	section_header(page_movement, 4, "GROUND")
	build_toggle_row(page_movement, 5, "noclip", "noclip", function(on)
		state.noclip = on
		if on then start_noclip() else stop_noclip() end
	end)
	build_toggle_row(page_movement, 6, "speed", "speed", function(on)
		state.speed = on
		if on then start_speed() else stop_speed() end
	end)
	build_slider_row(page_movement, 7, "walk speed", 16, 400, state.walk_speed, function(v)
		state.walk_speed = v
		if state.speed then humanoid.WalkSpeed = v end
	end)
	build_toggle_row(page_movement, 8, "inf jump", "inf_jump", function(on)
		state.inf_jump = on
		if on then start_inf_jump() else stop_inf_jump() end
	end)
	build_toggle_row(page_movement, 9, "click tp", "click_tp", function(on)
		state.click_tp = on
		if on then start_click_tp() else stop_click_tp() end
	end)

	section_header(page_movement, 10, "CHECKPOINTS")
	local checkpoint_list_frame = Instance.new("Frame")
	checkpoint_list_frame.Size = UDim2.new(1, 0, 0, 0)
	checkpoint_list_frame.AutomaticSize = Enum.AutomaticSize.Y
	checkpoint_list_frame.BackgroundTransparency = 1
	checkpoint_list_frame.LayoutOrder = 11
	checkpoint_list_frame.Parent = page_movement
	local cp_list_layout = Instance.new("UIListLayout")
	cp_list_layout.Padding = UDim.new(0, 8)
	cp_list_layout.SortOrder = Enum.SortOrder.LayoutOrder
	cp_list_layout.Parent = checkpoint_list_frame

	local cp_name_box
	local function rebuild_checkpoint_rows()
		for _, child in ipairs(checkpoint_list_frame:GetChildren()) do
			if child:IsA("Frame") then child:Destroy() end
		end
		for i, cp in ipairs(state.checkpoints) do
			local row = Instance.new("Frame")
			row.Size = UDim2.new(1, 0, 0, 44)
			row.BackgroundColor3 = theme.panel_alt
			row.LayoutOrder = i
			row.Parent = checkpoint_list_frame
			corner(row, 10)
			stroke(row, theme.stroke, 1)

			local lbl = Instance.new("TextLabel")
			lbl.Size = UDim2.new(1, -230, 1, 0)
			lbl.Position = UDim2.new(0, 14, 0, 0)
			lbl.BackgroundTransparency = 1
			lbl.Text = cp.name
			lbl.TextColor3 = theme.text
			lbl.Font = Enum.Font.GothamMedium
			lbl.TextSize = 13
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.Parent = row

			local bind_btn = Instance.new("TextButton")
			bind_btn.Size = UDim2.new(0, 56, 0, 24)
			bind_btn.Position = UDim2.new(1, -196, 0.5, -12)
			bind_btn.BackgroundColor3 = theme.off
			bind_btn.Text = cp.bind and cp.bind.Name or "none"
			bind_btn.TextColor3 = theme.subtext
			bind_btn.Font = Enum.Font.GothamBold
			bind_btn.TextSize = 11
			bind_btn.AutoButtonColor = false
			bind_btn.Parent = row
			corner(bind_btn, 6)
			stroke(bind_btn, theme.stroke, 1)
			bind_btn.MouseButton1Click:Connect(function()
				capturing_for = "__checkpoint_" .. i
				bind_btn.Text = "..."
				bind_btn.TextColor3 = theme.accent
			end)
			module_rows["__checkpoint_" .. i] = { bind_btn = bind_btn, is_checkpoint = true, index = i }

			local goto_btn = Instance.new("TextButton")
			goto_btn.Size = UDim2.new(0, 60, 0, 24)
			goto_btn.Position = UDim2.new(1, -134, 0.5, -12)
			goto_btn.BackgroundColor3 = theme.accent_dim
			goto_btn.Text = "goto"
			goto_btn.TextColor3 = theme.text
			goto_btn.Font = Enum.Font.GothamBold
			goto_btn.TextSize = 11
			goto_btn.AutoButtonColor = false
			goto_btn.Parent = row
			corner(goto_btn, 6)
			goto_btn.MouseButton1Click:Connect(function() goto_checkpoint(i) end)

			local override_btn = Instance.new("TextButton")
			override_btn.Size = UDim2.new(0, 68, 0, 24)
			override_btn.Position = UDim2.new(1, -70, 0.5, -12)
			override_btn.BackgroundColor3 = theme.off
			override_btn.Text = "override"
			override_btn.TextColor3 = theme.subtext
			override_btn.Font = Enum.Font.GothamBold
			override_btn.TextSize = 10
			override_btn.AutoButtonColor = false
			override_btn.Parent = row
			corner(override_btn, 6)
			stroke(override_btn, theme.stroke, 1)
			override_btn.MouseButton1Click:Connect(function() create_checkpoint(cp.name, i) end)
		end
	end

	local cp_create_row = Instance.new("Frame")
	cp_create_row.Size = UDim2.new(1, 0, 0, 44)
	cp_create_row.BackgroundColor3 = theme.panel_alt
	cp_create_row.LayoutOrder = 12
	cp_create_row.Parent = page_movement
	corner(cp_create_row, 10)
	stroke(cp_create_row, theme.stroke, 1)

	cp_name_box = Instance.new("TextBox")
	cp_name_box.Size = UDim2.new(1, -220, 0, 26)
	cp_name_box.Position = UDim2.new(0, 14, 0.5, -13)
	cp_name_box.BackgroundColor3 = theme.off
	cp_name_box.PlaceholderText = "checkpoint name..."
	cp_name_box.PlaceholderColor3 = theme.subtext
	cp_name_box.Text = ""
	cp_name_box.TextColor3 = theme.text
	cp_name_box.Font = Enum.Font.Gotham
	cp_name_box.TextSize = 12
	cp_name_box.ClearTextOnFocus = false
	cp_name_box.Parent = cp_create_row
	corner(cp_name_box, 6)
	stroke(cp_name_box, theme.stroke, 1)

	local cp_create_btn = Instance.new("TextButton")
	cp_create_btn.Size = UDim2.new(0, 110, 0, 26)
	cp_create_btn.Position = UDim2.new(1, -124, 0.5, -13)
	cp_create_btn.BackgroundColor3 = theme.accent_dim
	cp_create_btn.Text = "create checkpoint"
	cp_create_btn.TextColor3 = theme.text
	cp_create_btn.Font = Enum.Font.GothamBold
	cp_create_btn.TextSize = 11
	cp_create_btn.AutoButtonColor = false
	cp_create_btn.Parent = cp_create_row
	corner(cp_create_btn, 7)
	cp_create_btn.MouseButton1Click:Connect(function()
		local name = cp_name_box.Text ~= "" and cp_name_box.Text or ("checkpoint " .. (#state.checkpoints + 1))
		create_checkpoint(name)
		cp_name_box.Text = ""
		rebuild_checkpoint_rows()
	end)
	module_rows["__create_checkpoint"] = {
		bind_btn = nil, is_create_checkpoint_hotkey = true,
	}

	rebuild_checkpoint_rows()

	----------------------------------------------------------------
	-- combat tab
	----------------------------------------------------------------
	section_header(page_combat, 1, "AUTO")
	build_toggle_row(page_combat, 2, "aimbot", "aimbot", function(on)
		state.aimbot = on
		if on then start_aimbot() else stop_aimbot() end
	end)
	build_toggle_row(page_combat, 3, "spinbot", "spinbot", function(on)
		state.spinbot = on
		if on then start_spinbot() else stop_spinbot() end
	end)
	build_slider_row(page_combat, 4, "hitbox size", 1, 20, state.hitbox_size, function(v)
		state.hitbox_size = v
		if state.hitbox_expander then apply_hitbox() end
	end)
	build_toggle_row(page_combat, 5, "hitbox expander", nil, function(on)
		state.hitbox_expander = on
		if on then start_hitbox() else stop_hitbox() end
	end)

	section_header(page_combat, 6, "TARGETED")
	local target_card = Instance.new("Frame")
	target_card.Size = UDim2.new(1, 0, 0, 104)
	target_card.BackgroundColor3 = theme.panel_alt
	target_card.LayoutOrder = 7
	target_card.Parent = page_combat
	corner(target_card, 10)
	stroke(target_card, theme.stroke, 1)

	local target_label = Instance.new("TextLabel")
	target_label.Size = UDim2.new(1, -24, 0, 18)
	target_label.Position = UDim2.new(0, 14, 0, 8)
	target_label.BackgroundTransparency = 1
	target_label.Text = "target player"
	target_label.TextColor3 = theme.text
	target_label.Font = Enum.Font.GothamMedium
	target_label.TextSize = 13
	target_label.TextXAlignment = Enum.TextXAlignment.Left
	target_label.Parent = target_card

	local target_box = Instance.new("TextBox")
	target_box.Size = UDim2.new(1, -28, 0, 28)
	target_box.Position = UDim2.new(0, 14, 0, 30)
	target_box.BackgroundColor3 = theme.off
	target_box.PlaceholderText = "username..."
	target_box.PlaceholderColor3 = theme.subtext
	target_box.Text = ""
	target_box.TextColor3 = theme.text
	target_box.Font = Enum.Font.Gotham
	target_box.TextSize = 12
	target_box.ClearTextOnFocus = false
	target_box.Parent = target_card
	corner(target_box, 6)
	stroke(target_box, theme.stroke, 1)

	local function make_action_btn(parent, x_offset, y_offset, width, text, color, callback)
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(0, width, 0, 28)
		btn.Position = UDim2.new(0, x_offset, 0, y_offset)
		btn.BackgroundColor3 = color
		btn.Text = text
		btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 12
		btn.AutoButtonColor = false
		btn.Parent = parent
		corner(btn, 7)
		btn.MouseButton1Click:Connect(callback)
		return btn
	end

	make_action_btn(target_card, 14, 66, 220, "teleport to", theme.accent_dim, function()
		local plr = get_player_by_partial_name(target_box.Text)
		if plr then teleport_to(plr) end
	end)
	make_action_btn(target_card, 242, 66, 120, "fling", theme.danger, function()
		local plr = get_player_by_partial_name(target_box.Text)
		if plr then fling_self_into(plr) end
	end)

	build_button_row(page_combat, 8, "fling all players", "fling all", fling_all)

	----------------------------------------------------------------
	-- visual tab
	----------------------------------------------------------------
	section_header(page_visual, 1, "PLAYER ESP")
	build_toggle_row(page_visual, 2, "player esp", nil, function(on) state.esp_player = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 3, "box (2d, through walls)", nil, function(on) state.esp_box = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 4, "skeleton", nil, function(on) state.esp_skeleton = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 5, "outline", nil, function(on) state.esp_outline = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 6, "hp bar", nil, function(on) state.esp_health = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 7, "distance", nil, function(on) state.esp_distance = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 8, "name", nil, function(on) state.esp_name = on; refresh_esp_active() end)
	build_toggle_row(page_visual, 9, "tracer (eye-center origin)", nil, function(on) state.esp_tracer = on; refresh_esp_active() end)

	section_header(page_visual, 10, "WORLD")
	build_toggle_row(page_visual, 11, "fullbright", nil, function(on)
		state.fullbright = on
		if on then start_fullbright() else stop_fullbright() end
	end)
	build_toggle_row(page_visual, 12, "xray", nil, function(on)
		state.xray = on
		if on then start_xray() else stop_xray() end
	end)
	build_slider_row(page_visual, 13, "time of day", 0, 24, state.time_of_day, function(v)
		state.time_of_day = v
		apply_time()
	end)
	build_slider_row(page_visual, 14, "fov", 30, 120, state.fov, function(v)
		state.fov = v
		apply_fov()
	end)

	----------------------------------------------------------------
	-- misc tab
	----------------------------------------------------------------
	section_header(page_misc, 1, "UTILITY")
	build_toggle_row(page_misc, 2, "anti-afk", nil, function(on)
		state.anti_afk = on
		if on then start_anti_afk() else stop_anti_afk() end
	end)
	build_toggle_row(page_misc, 3, "namehider", nil, function(on)
		state.namehider = on
		apply_name_display()
	end)
	build_textbox_row(page_misc, 4, "namechanger", "custom display name", function(text)
		state.custom_name = text
		apply_name_display()
	end)

	section_header(page_misc, 5, "SESSION")
	local info_row = Instance.new("Frame")
	info_row.Size = UDim2.new(1, 0, 0, 70)
	info_row.BackgroundColor3 = theme.panel_alt
	info_row.LayoutOrder = 6
	info_row.Parent = page_misc
	corner(info_row, 10)
	stroke(info_row, theme.stroke, 1)

	local info_lbl = Instance.new("TextLabel")
	info_lbl.Size = UDim2.new(1, -24, 1, -16)
	info_lbl.Position = UDim2.new(0, 14, 0, 8)
	info_lbl.BackgroundTransparency = 1
	info_lbl.Text = "player: " .. lp.Name .. "\nplace: " .. tostring(game.PlaceId)
	info_lbl.TextColor3 = theme.subtext
	info_lbl.Font = Enum.Font.Gotham
	info_lbl.TextSize = 12
	info_lbl.TextXAlignment = Enum.TextXAlignment.Left
	info_lbl.TextYAlignment = Enum.TextYAlignment.Top
	info_lbl.Parent = info_row

	----------------------------------------------------------------
	-- settings tab — config slots
	----------------------------------------------------------------
	section_header(page_settings, 1, "CONFIG SLOTS")
	local notice = Instance.new("TextLabel")
	notice.Size = UDim2.new(1, -24, 0, 18)
	notice.BackgroundTransparency = 1
	notice.Text = ""
	notice.TextColor3 = theme.subtext
	notice.Font = Enum.Font.Gotham
	notice.TextSize = 11
	notice.TextXAlignment = Enum.TextXAlignment.Left
	notice.LayoutOrder = 2
	notice.Parent = page_settings

	for slot = 1, CONFIG_SLOTS do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 44)
		row.BackgroundColor3 = theme.panel_alt
		row.LayoutOrder = 2 + slot
		row.Parent = page_settings
		corner(row, 10)
		stroke(row, theme.stroke, 1)

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, -240, 1, 0)
		label.Position = UDim2.new(0, 14, 0, 0)
		label.BackgroundTransparency = 1
		label.Text = "slot " .. slot
		label.TextColor3 = theme.text
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 13
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = row

		local save_btn = Instance.new("TextButton")
		save_btn.Size = UDim2.new(0, 100, 0, 26)
		save_btn.Position = UDim2.new(1, -220, 0.5, -13)
		save_btn.BackgroundColor3 = theme.accent_dim
		save_btn.Text = "save"
		save_btn.TextColor3 = theme.text
		save_btn.Font = Enum.Font.GothamBold
		save_btn.TextSize = 12
		save_btn.AutoButtonColor = false
		save_btn.Parent = row
		corner(save_btn, 7)
		save_btn.MouseButton1Click:Connect(function()
			save_config(slot)
			notice.Text = "saved to slot " .. slot
		end)

		local load_btn = Instance.new("TextButton")
		load_btn.Size = UDim2.new(0, 100, 0, 26)
		load_btn.Position = UDim2.new(1, -110, 0.5, -13)
		load_btn.BackgroundColor3 = theme.off
		load_btn.Text = "load"
		load_btn.TextColor3 = theme.text
		load_btn.Font = Enum.Font.GothamBold
		load_btn.TextSize = 12
		load_btn.AutoButtonColor = false
		load_btn.Parent = row
		corner(load_btn, 7)
		stroke(load_btn, theme.stroke, 1)
		load_btn.MouseButton1Click:Connect(function()
			local data = load_config(slot)
			if not data then
				notice.Text = "slot " .. slot .. " is empty"
				return
			end
			apply_config(data, refresh_esp_active)
			apply_fov()
			apply_time()
			rebuild_checkpoint_rows()
			notice.Text = "loaded slot " .. slot .. " — reopen gui for updated sliders/binds"
		end)
	end

	section_header(page_settings, 3 + CONFIG_SLOTS, "GENERAL")
	build_toggle_row(page_settings, 4 + CONFIG_SLOTS, "toggle gui", "gui_toggle", function() end)

	select_tab("movement")

	----------------------------------------------------------------
	-- resize handle (bottom-right corner drag)
	----------------------------------------------------------------
	local resize_handle = Instance.new("Frame")
	resize_handle.Size = UDim2.new(0, 18, 0, 18)
	resize_handle.Position = UDim2.new(1, -18, 1, -18)
	resize_handle.BackgroundTransparency = 1
	resize_handle.ZIndex = 10
	resize_handle.Parent = main

	local resize_glyph = Instance.new("TextLabel")
	resize_glyph.Size = UDim2.new(1, 0, 1, 0)
	resize_glyph.BackgroundTransparency = 1
	resize_glyph.Text = "\u{2921}"
	resize_glyph.TextColor3 = theme.subtext
	resize_glyph.Font = Enum.Font.GothamBold
	resize_glyph.TextSize = 14
	resize_glyph.Rotation = 90
	resize_glyph.Parent = resize_handle

	local resizing, resize_start, start_size = false, nil, nil
	local MIN_W, MIN_H = 480, 340

	resize_handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			resizing = true
			resize_start = input.Position
			start_size = main.Size
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then resizing = false end
			end)
		end
	end)

	user_input.InputChanged:Connect(function(input)
		if resizing and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - resize_start
			local new_w = math.max(MIN_W, start_size.X.Offset + delta.X)
			local new_h = math.max(MIN_H, start_size.Y.Offset + delta.Y)
			main.Size = UDim2.new(0, new_w, 0, new_h)
		end
	end)

	----------------------------------------------------------------
	-- whole-panel drag (titlebar)
	----------------------------------------------------------------
	local dragging, drag_start, start_pos

	local function begin_drag(input)
		dragging = true
		drag_start = input.Position
		start_pos = main.Position
		input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End then dragging = false end
		end)
	end

	titlebar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			begin_drag(input)
		end
	end)

	user_input.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - drag_start
			main.Position = UDim2.new(start_pos.X.Scale, start_pos.X.Offset + delta.X, start_pos.Y.Scale, start_pos.Y.Offset + delta.Y)
		end
	end)

	----------------------------------------------------------------
	-- show/hide + keybind capture + hotkeys (incl. per-checkpoint binds)
	----------------------------------------------------------------
	local visible = true
	local last_size = main.Size

	local function set_visible(v)
		visible = v
		if v then
			main.Visible = true
			tween(main, { Size = last_size }, 0.18)
		else
			last_size = main.Size
			tween(main, { Size = UDim2.new(main.Size.X.Scale, main.Size.X.Offset, 0, 0) }, 0.18)
		end
	end

	user_input.InputBegan:Connect(function(input, gpe)
		if capturing_for then
			if input.UserInputType == Enum.UserInputType.Keyboard then
				local row = module_rows[capturing_for]
				if row and row.is_checkpoint then
					state.checkpoints[row.index].bind = input.KeyCode
					row.bind_btn.Text = input.KeyCode.Name
					row.bind_btn.TextColor3 = theme.subtext
				else
					keybinds[capturing_for] = input.KeyCode
					if capturing_for == "gui_toggle" then
						hint_btn.Text = "menu: " .. input.KeyCode.Name
						hint_btn.TextColor3 = theme.subtext
					end
					if row and row.bind_btn then
						row.bind_btn.Text = input.KeyCode.Name
						row.bind_btn.TextColor3 = theme.subtext
					end
				end
				capturing_for = nil
			end
			return
		end

		if input.KeyCode == keybinds.gui_toggle then
			set_visible(not visible)
			return
		end

		if gpe then return end

		for _, cp in ipairs(state.checkpoints) do
			if cp.bind and input.KeyCode == cp.bind then
				goto_checkpoint(table.find(state.checkpoints, cp))
				return
			end
		end

		for key, row in pairs(module_rows) do
			if not row.is_checkpoint and not row.is_create_checkpoint_hotkey and keybinds[key] and input.KeyCode == keybinds[key] and key ~= "gui_toggle" then
				row.set(not row.get())
			end
		end
	end)
end

----------------------------------------------------------------
-- key gate wiring
----------------------------------------------------------------
local function accept_key()
	key_gui:Destroy()
	build_main_gui()

	-- autoload slot 1 if present
	local data = load_config(1)
	if data then
		apply_config(data, function() end)
	end
end

key_submit.MouseButton1Click:Connect(function()
	if check_key(key_box.Text) then
		accept_key()
	else
		key_sub.Text = "invalid key"
		key_sub.TextColor3 = theme.danger
	end
end)

key_box.FocusLost:Connect(function(enter_pressed)
	if enter_pressed and check_key(key_box.Text) then
		accept_key()
	end
end)
