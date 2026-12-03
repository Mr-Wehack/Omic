-- Модуль генерации, отрисовки меша (Безье в Реал / прямые углы 90° в ГОСТ),
-- отладки и анализа топологии проводов.
local solver = require("src.core.solver")

local M = {}

M.THICKNESS = 10.0       -- Базовая толщина провода в режиме Реал
M.GOST_THICKNESS = 5.0   -- Толщина линий соединений в режиме ГОСТ
M.SEGMENTS = 48          -- Количество сегментов кривой Безье
local ORTHO_MAX_SEGS = 8 -- Запас сегментов на один ортогональный провод (без пересоздания буфера)

-- Кэшируем виртуальное разрешение проекта один раз при загрузке
local PROJ_W = sys.get_config_int("display.width", 960)
local PROJ_H = sys.get_config_int("display.height", 640)

-- Порог сравнения координат для отслеживания изменений (грязный флаг)
local POS_EPS = 0.0001

-- Цветовые палитры для темного и светлого режимов (Реал и ГОСТ)
M.THEME_COLORS = {
	dark = {
		wire         = vmath.vector4(0.25, 0.65, 0.95, 1.0),
		preview      = vmath.vector4(0.45, 0.80, 1.00, 0.55),
		gost_wire    = vmath.vector4(0.86, 0.91, 0.97, 1.0),
		gost_preview = vmath.vector4(0.45, 0.80, 1.00, 0.65)
	},
	light = {
		wire         = vmath.vector4(0.10, 0.40, 0.75, 1.0),
		preview      = vmath.vector4(0.10, 0.40, 0.75, 0.50),
		gost_wire    = vmath.vector4(0.12, 0.16, 0.22, 1.0),
		gost_preview = vmath.vector4(0.15, 0.48, 0.85, 0.65)
	}
}

-- Текущие режимы отображения и трансформация стола (/board)
M.theme_mode = "dark"
M.view_mode = "real"
M.board_x = 0.0
M.board_y = 0.0
M.board_scale = 1.0

-- Экранные границы активной UI-панели для скрытия отладочного текста под ней
M.ui_bounds = {
	enabled = false,
	x1 = 0.0,
	y1 = 0.0,
	x2 = 0.0,
	y2 = 0.0
}

-- Преобразование идентификатора объекта в надежный строковый ключ
local function get_id_key(id)
	return tostring(id)
end

-- Генерация уникального строкового ключа для конкретного пина детали
local function get_pin_key(id_or_key, pin_idx)
	return tostring(id_or_key) .. ":" .. tostring(pin_idx)
end

-- Нормализация хеша типа детали в строковый тип для решателя MNA
local function resolve_solver_type(comp_hash)
	if comp_hash == hash("resistor") then
		return "resistor"
	elseif comp_hash == hash("direct_voltage_source")
	or comp_hash == hash("voltage_source")
	or comp_hash == hash("battery") then
		return "voltage_source"
	elseif comp_hash == hash("direct_current_source")
	or comp_hash == hash("current_source")
	or comp_hash == hash("dc_source") then
		return "current_source"
	end
	return "resistor"
end

-- Метатаблица для автоматического перевода userdata хешей в строковые ключи
local key_norm_mt = {
	__index = function(t, k)
		if type(k) ~= "string" then
			return rawget(t, tostring(k))
		end
		return nil
	end
}

-- Реестр пинов по ключу объекта (в локальных координатах стола /board)
M.pins = setmetatable({}, key_norm_mt)

-- Реестр параметров радиодеталей по ключу объекта
M.components = setmetatable({}, key_norm_mt)

-- Список активных соединений
M.connections = {}

-- Активные предпросмотры проводов
M.previews = setmetatable({}, key_norm_mt)

-- Рассчитанные данные цепи для отладки, интерфейса и шейдеров
M.circuit_results = {
	is_solved = false,
	potentials = {},
	branches = setmetatable({}, key_norm_mt),
	pin_nodes = {}
}

-- Кэшированное состояние меша и буфера вершин
M.mesh_id = nil
M.mesh_res = nil
M.mesh_enabled = false
M.buf = nil
M.buf_vertex_count = 0
M.mesh_dirty = true

-- Переиспользуемые векторы и сообщения для минимизации сборки мусора
local ZERO_VEC = vmath.vector3(0, 0, 0)
local ONE_VEC = vmath.vector3(1, 1, 1)
local IDENTITY_QUAT = vmath.quat()
local temp_text_pos = vmath.vector3(0, 0, 0)
local temp_text_msg = { text = "", position = temp_text_pos }

-- Переиспользуемые скалярные массивы для Безье и ортогональных ломаных без аллокаций
local pts_x = {}
local pts_y = {}
local seg_dx = {}
local seg_dy = {}
local left_x = {}
local left_y = {}
local right_x = {}
local right_y = {}

local raw_ox = {}
local raw_oy = {}
local clean_ox = {}
local clean_oy = {}

-- Обновление кэшированной трансформации стола (/board)
function M.set_board_transform(x, y, scale)
	M.board_x = x or 0.0
	M.board_y = y or 0.0
	M.board_scale = scale or 1.0
end

-- Перевод локальных координат стола (/board) в мировые координаты
function M.local_to_world(lx, ly)
	return M.board_x + lx * M.board_scale, M.board_y + ly * M.board_scale
end

-- Переключение темы проводов
function M.set_theme_mode(theme_mode)
	if theme_mode and M.theme_mode ~= theme_mode then
		M.theme_mode = theme_mode
		M.mesh_dirty = true
	end
end

-- Переключение режима отображения (real / gost)
function M.set_view_mode(view_mode)
	if view_mode and M.view_mode ~= view_mode then
		M.view_mode = view_mode
		M.mesh_dirty = true
	end
end

-- Обновление экранных границ UI-панели (в пикселях окна)
function M.set_ui_bounds(x1, y1, x2, y2)
	M.ui_bounds.enabled = true
	M.ui_bounds.x1 = x1
	M.ui_bounds.y1 = y1
	M.ui_bounds.x2 = x2
	M.ui_bounds.y2 = y2
end

-- Проверка пересечения прямоугольника отладочного текста с UI-панелью
function M.is_rect_over_ui(x, y, width, height)
	local b = M.ui_bounds
	if not b.enabled then
		return false
	end
	return (x + width) >= b.x1 and x <= b.x2 and y >= b.y1 and (y - height) <= b.y2
end

-- Перевод мировых координат в экранные координаты окна для отрисовки отладочного текста
function M.world_to_screen(world_x, world_y)
	local win_w, win_h = window.get_size()
	temp_text_pos.x = world_x + (win_w - PROJ_W) * 0.5
	temp_text_pos.y = world_y + (win_h - PROJ_H) * 0.5
	temp_text_pos.z = 0
	return temp_text_pos
end

-- Безопасный вывод отладочного текста: не рисует поверх UI-панели
function M.draw_debug_text(text, world_x, world_y)
	local pos = M.world_to_screen(world_x, world_y)
	local est_w = #text * 8.0
	local est_h = 14.0
	if M.is_rect_over_ui(pos.x, pos.y, est_w, est_h) then
		return
	end
	temp_text_msg.text = text
	temp_text_msg.position = pos
	msg.post("@render:", "draw_text", temp_text_msg)
end

-- Получение номера узла для конкретного пина детали
function M.get_pin_node(id, pin_idx)
	local p_key = get_pin_key(id, pin_idx)
	return M.circuit_results.pin_nodes[p_key]
end

-- Регистрация электрических свойств детали
function M.register_component_data(id, comp_type, value)
	local key = get_id_key(id)
	local comp = rawget(M.components, key)
	if not comp then
		rawset(M.components, key, {
			raw_id = id,
			comp_type = comp_type or hash("resistor"),
			value = value or 20.0
		})
	else
		comp.raw_id = id
		if comp_type then comp.comp_type = comp_type end
		if value then comp.value = value end
	end
end

-- Полное удаление детали из реестров и отключение всех ее проводов
function M.unregister_component(id)
	local key = get_id_key(id)
	if not rawget(M.pins, key) and not rawget(M.components, key) then
		return
	end

	for i = #M.connections, 1, -1 do
		local conn = M.connections[i]
		if conn.from_key == key or conn.to_key == key then
			table.remove(M.connections, i)
		end
	end

	rawset(M.pins, key, nil)
	rawset(M.components, key, nil)
	rawset(M.previews, key, nil)
	rawset(M.circuit_results.branches, key, nil)
	M.mesh_dirty = true

	print(string.format("[Omic Редактор] Удалена деталь %s", key))
	M.recalculate_circuit()
end

-- Регистрация локальных координат и направлений пинов детали (в координатах /board, без аллокаций)
function M.register_pins(id, p1x, p1y, d1x, d1y, p2x, p2y, d2x, d2y, scale, comp_type, value)
	local key = get_id_key(id)
	scale = scale or 1.0

	local p = rawget(M.pins, key)
	if not p then
		rawset(M.pins, key, {
			raw_id = id,
			scale = scale,
			[1] = { x = p1x, y = p1y, dx = d1x, dy = d1y },
			[2] = { x = p2x, y = p2y, dx = d2x, dy = d2y }
		})
		M.mesh_dirty = true
	else
		local pin1 = p[1]
		local pin2 = p[2]
		if math.abs(pin1.x - p1x) > POS_EPS
		or math.abs(pin1.y - p1y) > POS_EPS
		or math.abs(pin1.dx - d1x) > POS_EPS
		or math.abs(pin1.dy - d1y) > POS_EPS
		or math.abs(pin2.x - p2x) > POS_EPS
		or math.abs(pin2.y - p2y) > POS_EPS
		or math.abs(pin2.dx - d2x) > POS_EPS
		or math.abs(pin2.dy - d2y) > POS_EPS
		or math.abs(p.scale - scale) > POS_EPS then
			pin1.x, pin1.y, pin1.dx, pin1.dy = p1x, p1y, d1x, d1y
			pin2.x, pin2.y, pin2.dx, pin2.dy = p2x, p2y, d2x, d2y
			p.scale = scale
			M.mesh_dirty = true
		end
		p.raw_id = id
	end

	local comp = rawget(M.components, key)
	if not comp then
		M.register_component_data(id, comp_type, value)
	else
		if comp_type and comp.comp_type ~= comp_type then comp.comp_type = comp_type end
		if value and comp.value ~= value then comp.value = value end
	end
end

-- Поиск ближайшего пина к курсору мыши (координаты и радиус в локальном пространстве /board)
function M.find_closest_pin(mouse_lx, mouse_ly, hit_radius, ignore_id, ignore_pin)
	local ignore_key = ignore_id and get_id_key(ignore_id) or nil
	local best_key = nil
	local best_pin = nil
	local best_dist_sq = math.huge

	for key, pins_data in pairs(M.pins) do
		local base_r = math.max(hit_radius, 35.0 * (pins_data.scale or 1.0))
		local base_r_sq = base_r * base_r
		for pin_idx = 1, 2 do
			if not (key == ignore_key and pin_idx == ignore_pin) then
				local pin = pins_data[pin_idx]
				local dx = pin.x - mouse_lx
				local dy = pin.y - mouse_ly
				local dist_sq = dx * dx + dy * dy
				if dist_sq <= base_r_sq and dist_sq < best_dist_sq then
					best_dist_sq = dist_sq
					best_key = key
					best_pin = pin_idx
				end
			end
		end
	end
	return best_key, best_pin
end

-- Добавление нового соединения между пинами и запуск пересчета схемы
function M.connect(from_id, from_pin, to_id, to_pin)
	local from_key = get_id_key(from_id)
	local to_key = get_id_key(to_id)

	if from_key == to_key and from_pin == to_pin then return end

	for _, conn in ipairs(M.connections) do
		local same_dir = (conn.from_key == from_key and conn.from_pin == from_pin and conn.to_key == to_key and conn.to_pin == to_pin)
		local rev_dir  = (conn.from_key == to_key and conn.from_pin == to_pin and conn.to_key == from_key and conn.to_pin == from_pin)
		if same_dir or rev_dir then
			return
		end
	end

	table.insert(M.connections, {
		from_id = from_key,
		from_key = from_key,
		from_pin = from_pin,
		to_id = to_key,
		to_key = to_key,
		to_pin = to_pin
	})

	M.mesh_dirty = true
	M.recalculate_circuit()
end

-- Удаление провода от указанного пина детали при нажатии ПКМ
function M.disconnect_pin(id, pin_idx)
	local key = get_id_key(id)
	local removed = false

	for i = #M.connections, 1, -1 do
		local conn = M.connections[i]
		if (conn.from_key == key and conn.from_pin == pin_idx) or (conn.to_key == key and conn.to_pin == pin_idx) then
			table.remove(M.connections, i)
			removed = true
			break
		end
	end

	if removed then
		M.mesh_dirty = true
		print(string.format("[Omic Редактор] Удален провод от детали %s (пин %d)", key, pin_idx))
		M.recalculate_circuit()
	end
	return removed
end

-- Сборка топологии графа и запуск математического решателя
function M.recalculate_circuit()
	M.circuit_results.is_solved = false
	M.circuit_results.potentials = {}
	M.circuit_results.branches = setmetatable({}, key_norm_mt)
	M.circuit_results.pin_nodes = {}

	if #M.connections == 0 then
		return
	end

	local adj = {}
	local active_pins = {}

	local function ensure_pin_in_graph(pin_key)
		if not adj[pin_key] then
			adj[pin_key] = {}
			table.insert(active_pins, pin_key)
		end
	end

	for _, conn in ipairs(M.connections) do
		local k1 = get_pin_key(conn.from_key, conn.from_pin)
		local k2 = get_pin_key(conn.to_key, conn.to_pin)
		ensure_pin_in_graph(k1)
		ensure_pin_in_graph(k2)
		table.insert(adj[k1], k2)
		table.insert(adj[k2], k1)
	end

	local pin_to_raw_node = {}
	local raw_node_count = 0

	local function dfs(current_key, node_id)
		pin_to_raw_node[current_key] = node_id
		for _, neighbor_key in ipairs(adj[current_key]) do
			if not pin_to_raw_node[neighbor_key] then
				dfs(neighbor_key, node_id)
			end
		end
	end

	for _, pin_key in ipairs(active_pins) do
		if not pin_to_raw_node[pin_key] then
			raw_node_count = raw_node_count + 1
			dfs(pin_key, raw_node_count)
		end
	end

	for pin_key, r_node in pairs(pin_to_raw_node) do
		M.circuit_results.pin_nodes[pin_key] = r_node
	end

	local total_registered = 0
	local connected_components = {}
	local has_shorted_voltage_source = false

	for comp_key, comp_data in pairs(M.components) do
		total_registered = total_registered + 1
		local r1 = pin_to_raw_node[get_pin_key(comp_key, 1)]
		local r2 = pin_to_raw_node[get_pin_key(comp_key, 2)]
		local solver_type = resolve_solver_type(comp_data.comp_type)

		if r1 and r2 and r1 == r2 and solver_type == "voltage_source" then
			has_shorted_voltage_source = true
		end

		if r1 and r2 and r1 ~= r2 then
			table.insert(connected_components, {
				key = comp_key,
				raw_id = comp_data.raw_id,
				comp_type = comp_data.comp_type,
				type = solver_type,
				raw_n1 = r1,
				raw_n2 = r2,
				value = comp_data.value
			})
		end
	end

	if has_shorted_voltage_source then
		print("==========================================")
		print("[Omic Ошибка] Короткое замыкание: выводы источника напряжения соединены напрямую!")
		print("==========================================")
		return
	end

	local valid_components = connected_components
	local pruned = true
	while pruned do
		pruned = false
		local node_degree = {}
		for _, comp in ipairs(valid_components) do
			node_degree[comp.raw_n1] = (node_degree[comp.raw_n1] or 0) + 1
			node_degree[comp.raw_n2] = (node_degree[comp.raw_n2] or 0) + 1
		end

		local next_list = {}
		for _, comp in ipairs(valid_components) do
			if (node_degree[comp.raw_n1] or 0) >= 2 and (node_degree[comp.raw_n2] or 0) >= 2 then
				table.insert(next_list, comp)
			else
				pruned = true
			end
		end
		valid_components = next_list
	end

	local active_raw_nodes = {}
	local active_raw_nodes_list = {}
	for _, comp in ipairs(valid_components) do
		if not active_raw_nodes[comp.raw_n1] then
			active_raw_nodes[comp.raw_n1] = true
			table.insert(active_raw_nodes_list, comp.raw_n1)
		end
		if not active_raw_nodes[comp.raw_n2] then
			active_raw_nodes[comp.raw_n2] = true
			table.insert(active_raw_nodes_list, comp.raw_n2)
		end
	end

	print("==========================================")
	print(string.format("[Omic Топология] Деталей на столе: %d | Проводов: %d | Замкнутых узлов: %d | Деталей в контуре: %d",
		total_registered, #M.connections, #active_raw_nodes_list, #valid_components))

	if #valid_components == 0 or #active_raw_nodes_list < 2 then
		print("[Omic Расчет] Контур еще не замкнут. Соедините оба контакта источника и нагрузки в кольцо.")
		print("==========================================")
		return
	end

	local ground_raw_node = nil
	for _, comp in ipairs(valid_components) do
		if comp.type == "voltage_source" then
			ground_raw_node = comp.raw_n1
			break
		end
	end
	if not ground_raw_node then
		for _, comp in ipairs(valid_components) do
			if comp.type == "current_source" then
				ground_raw_node = comp.raw_n1
				break
			end
		end
	end
	if not ground_raw_node then
		ground_raw_node = active_raw_nodes_list[1]
	end

	local raw_to_solver_node = {}
	raw_to_solver_node[ground_raw_node] = 0
	local solver_nodes_count = 0

	for _, r_node in ipairs(active_raw_nodes_list) do
		if r_node ~= ground_raw_node then
			solver_nodes_count = solver_nodes_count + 1
			raw_to_solver_node[r_node] = solver_nodes_count
		end
	end

	for pin_key, r_node in pairs(pin_to_raw_node) do
		if raw_to_solver_node[r_node] ~= nil then
			M.circuit_results.pin_nodes[pin_key] = raw_to_solver_node[r_node]
		end
	end

	local solver_components = {}
	for _, comp in ipairs(valid_components) do
		local n1 = raw_to_solver_node[comp.raw_n1]
		local n2 = raw_to_solver_node[comp.raw_n2]

		if comp.type == "resistor" then
			table.insert(solver_components, {
				key = comp.key, raw_id = comp.raw_id, type = "resistor", n1 = n1, n2 = n2, r = comp.value
			})
		elseif comp.type == "voltage_source" then
			table.insert(solver_components, {
				key = comp.key, raw_id = comp.raw_id, type = "voltage_source", n1 = n1, n2 = n2, v = comp.value
			})
		else
			table.insert(solver_components, {
				key = comp.key, raw_id = comp.raw_id, type = "current_source", n1 = n1, n2 = n2, i = comp.value
			})
		end
	end

	local potentials, vs_currents = solver.solve_circuit(solver_nodes_count, solver_components)
	if not potentials then
		print("[Omic Ошибка] Матрица схемы вырождена: возможно КЗ источников напряжения, конфликт ЭДС или нет пути для тока.")
		print("==========================================")
		return
	end

	M.circuit_results.is_solved = true
	M.circuit_results.potentials = potentials

	for node_idx = 0, solver_nodes_count do
		print(string.format("  Потенциал Узла [%d] = %.4f В", node_idx, potentials[node_idx] or 0))
	end
	print("------------------------------------------")

	for _, comp in ipairs(solver_components) do
		local u, i, signed_i = solver.get_branch_values(comp, potentials, vs_currents)
		local power = u * i
		rawset(M.circuit_results.branches, comp.key, {
			voltage = u,
			current = i,
			signed_current = signed_i,
			power = power,
			n1 = comp.n1,
			n2 = comp.n2
		})

		local type_label = "Резистор"
		if comp.type == "voltage_source" then
			type_label = "Источник напряжения"
		elseif comp.type == "current_source" then
			type_label = "Источник тока"
		end

		print(string.format("  [%s %s] Узлы (%d -> %d) | U = %.3f В | I = %.3f А | P = %.3f Вт",
			type_label, comp.key, comp.n1, comp.n2, u, i, power))
	end
	print("==========================================")
end

-- Установка предпросмотра тянущегося провода (в локальных координатах /board)
function M.set_preview(id, sx, sy, sdx, sdy, ex, ey, edx, edy, color, scale)
	local key = get_id_key(id)
	local prev = rawget(M.previews, key)
	scale = scale or 1.0

	if not prev then
		rawset(M.previews, key, {
			sx = sx, sy = sy, sdx = sdx, sdy = sdy,
			ex = ex, ey = ey, edx = edx, edy = edy,
			color = color, scale = scale
		})
		M.mesh_dirty = true
	else
		if math.abs(prev.sx - sx) > POS_EPS
		or math.abs(prev.sy - sy) > POS_EPS
		or math.abs(prev.ex - ex) > POS_EPS
		or math.abs(prev.ey - ey) > POS_EPS
		or prev.edx ~= edx
		or prev.edy ~= edy
		or prev.color ~= color
		or math.abs(prev.scale - scale) > POS_EPS then
			prev.sx, prev.sy, prev.sdx, prev.sdy = sx, sy, sdx, sdy
			prev.ex, prev.ey, prev.edx, prev.edy = ex, ey, edx, edy
			prev.color = color
			prev.scale = scale
			M.mesh_dirty = true
		end
	end
end

-- Очистка предпросмотра провода
function M.clear_preview(id)
	local key = get_id_key(id)
	if rawget(M.previews, key) ~= nil then
		rawset(M.previews, key, nil)
		M.mesh_dirty = true
	end
end

-- Приведение произвольного вектора направления к ближайшей координатной оси (для ГОСТ 90°)
local function snap_to_axis(dx, dy)
	if math.abs(dx) >= math.abs(dy) then
		return (dx >= 0) and 1.0 or -1.0, 0.0
	else
		return 0.0, (dy >= 0) and 1.0 or -1.0
	end
end

-- Умная ортогональная трассировка (90°): чистый Г-угол / П-скоба / Z-изгиб или обход корпуса детали
local function build_ortho_polyline(sx, sy, sdx, sdy, ex, ey, edx, edy, scale)
	scale = scale or 1.0
	local stub = 28.0 * scale      -- Минимальный прямой выход от контакта
	local detour = 70.0 * scale    -- Отступ при обходе корпуса детали
	local body_clear = 65.0 * scale -- Половина высоты/ширины корпуса с запасом

	local asx, asy = snap_to_axis(sdx, sdy)
	local x1 = sx + asx * stub
	local y1 = sy + asy * stub

	local n = 0
	local function push_raw(x, y)
		n = n + 1
		raw_ox[n] = x
		raw_oy[n] = y
	end

	push_raw(sx, sy)

	if edx and edy then
		local aex, aey = snap_to_axis(edx, edy)
		local x2 = ex + aex * stub
		local y2 = ey + aey * stub

		if asx ~= 0.0 and aex ~= 0.0 then
			-- Оба пина горизонтальные
			if asx == aex then
				-- Смотрят в одну сторону: чистая П-образная скоба по внешнему краю без лишних ступенек
				local outer_x = (asx > 0.0) and math.max(x1, x2) or math.min(x1, x2)
				push_raw(outer_x, sy)
				push_raw(outer_x, ey)
			elseif (x2 - x1) * asx >= 0.0 then
				-- Смотрят навстречу друг другу: аккуратный Z-изгиб по центру
				local mid_x = (x1 + x2) * 0.5
				push_raw(mid_x, sy)
				push_raw(mid_x, ey)
			else
				-- Смотрят в противоположные стороны / перекрываются: обходим корпуса деталей
				local mid_y
				if math.abs(ey - sy) >= body_clear * 2.0 then
					mid_y = (sy + ey) * 0.5
				elseif sy >= ey then
					mid_y = math.max(sy, ey) + detour
				else
					mid_y = math.min(sy, ey) - detour
				end
				push_raw(x1, sy)
				push_raw(x1, mid_y)
				push_raw(x2, mid_y)
				push_raw(x2, ey)
			end

		elseif asy ~= 0.0 and aey ~= 0.0 then
			-- Оба пина вертикальные
			if asy == aey then
				-- Смотрят в одну сторону: чистая П-образная скоба сверху или снизу
				local outer_y = (asy > 0.0) and math.max(y1, y2) or math.min(y1, y2)
				push_raw(sx, outer_y)
				push_raw(ex, outer_y)
			elseif (y2 - y1) * asy >= 0.0 then
				-- Смотрят навстречу друг другу: аккуратный Z-изгиб по центру
				local mid_y = (y1 + y2) * 0.5
				push_raw(sx, mid_y)
				push_raw(ex, mid_y)
			else
				-- Обход корпусов деталей сбоку
				local mid_x
				if math.abs(ex - sx) >= body_clear * 2.0 then
					mid_x = (sx + ex) * 0.5
				elseif sx >= ex then
					mid_x = math.max(sx, ex) + detour
				else
					mid_x = math.min(sx, ex) - detour
				end
				push_raw(sx, y1)
				push_raw(mid_x, y1)
				push_raw(mid_x, y2)
				push_raw(ex, y2)
			end

		elseif asx ~= 0.0 then
			-- Старт горизонтальный, финиш вертикальный
			if (ex - sx) * asx >= stub * 0.5 and (sy - ey) * aey >= stub * 0.5 then
				-- Чистый Г-образный прямой угол (1 изгиб)
				push_raw(ex, sy)
			elseif (ex - x1) * asx >= 0.0 or math.abs(y2 - sy) >= body_clear then
				-- Выход от обоих контактов и обход без пересечения корпусов
				push_raw(x1, sy)
				push_raw(x1, y2)
				push_raw(ex, y2)
			else
				-- Цель позади старта на той же высоте: обходим корпус сверху или снизу
				local detour_y = (aey > 0.0) and math.max(sy + detour, y2) or math.min(sy - detour, y2)
				push_raw(x1, sy)
				push_raw(x1, detour_y)
				push_raw(ex, detour_y)
			end

		else
			-- Старт вертикальный, финиш горизонтальный
			if (ey - sy) * asy >= stub * 0.5 and (sx - ex) * aex >= stub * 0.5 then
				-- Чистый Г-образный прямой угол (1 изгиб)
				push_raw(sx, ey)
			elseif (ey - y1) * asy >= 0.0 or math.abs(x2 - sx) >= body_clear then
				-- Выход от обоих контактов и обход без пересечения корпусов
				push_raw(sx, y1)
				push_raw(x2, y1)
				push_raw(x2, ey)
			else
				-- Цель позади старта на той же вертикали: обходим корпус справа или слева
				local detour_x = (aex > 0.0) and math.max(sx + detour, x2) or math.min(sx - detour, x2)
				push_raw(sx, y1)
				push_raw(detour_x, y1)
				push_raw(detour_x, ey)
			end
		end

		push_raw(ex, ey)
	else
		-- Предпросмотр тянущегося провода к курсору мыши
		if asx ~= 0.0 then
			if (ex - sx) * asx >= 0.0 then
				push_raw(ex, sy)
			else
				push_raw(x1, sy)
				push_raw(x1, ey)
			end
		else
			if (ey - sy) * asy >= 0.0 then
				push_raw(sx, ey)
			else
				push_raw(sx, y1)
				push_raw(ex, y1)
			end
		end
		push_raw(ex, ey)
	end

	-- Удаляем совпадающие и коллинеарные промежуточные точки для идеальных углов
	local c = 0
	for i = 1, n do
		local px = raw_ox[i]
		local py = raw_oy[i]
		if c == 0 or math.abs(px - clean_ox[c]) > 0.01 or math.abs(py - clean_oy[c]) > 0.01 then
			if c >= 2 then
				local dx1 = clean_ox[c] - clean_ox[c - 1]
				local dy1 = clean_oy[c] - clean_oy[c - 1]
				local dx2 = px - clean_ox[c]
				local dy2 = py - clean_oy[c]
				local cross = dx1 * dy2 - dy1 * dx2
				local dot = dx1 * dx2 + dy1 * dy2
				if math.abs(cross) < 0.01 and dot >= 0.0 then
					clean_ox[c] = px
					clean_oy[c] = py
				else
					c = c + 1
					clean_ox[c] = px
					clean_oy[c] = py
				end
			else
				c = c + 1
				clean_ox[c] = px
				clean_oy[c] = py
			end
		end
	end

	return c
end

-- Нахождение середины ортогональной ломаной (по длине) для размещения подписи провода
local function get_ortho_midpoint(pt_count)
	if pt_count < 2 then
		return clean_ox[1] or 0.0, clean_oy[1] or 0.0
	end
	local total_len = 0.0
	for i = 1, pt_count - 1 do
		local dx = clean_ox[i + 1] - clean_ox[i]
		local dy = clean_oy[i + 1] - clean_oy[i]
		total_len = total_len + math.sqrt(dx * dx + dy * dy)
	end
	local half = total_len * 0.5
	local acc = 0.0
	for i = 1, pt_count - 1 do
		local dx = clean_ox[i + 1] - clean_ox[i]
		local dy = clean_oy[i + 1] - clean_oy[i]
		local seg_len = math.sqrt(dx * dx + dy * dy)
		if acc + seg_len >= half and seg_len > 0.0001 then
			local t = (half - acc) / seg_len
			return clean_ox[i] + dx * t, clean_oy[i] + dy * t
		end
		acc = acc + seg_len
	end
	return clean_ox[pt_count], clean_oy[pt_count]
end

-- Скалярный расчет 4 контрольных точек кубической кривой Безье с плавным огибанием корпуса
local function get_control_points_xy(sx, sy, sdx, sdy, ex, ey, edx, edy, scale)
	scale = scale or 1.0
	local delta_x = ex - sx
	local delta_y = ey - sy
	local dist = math.sqrt(delta_x * delta_x + delta_y * delta_y)
	local base_len = math.max(40.0 * scale, dist * 0.35)

	local p0x, p0y = sx, sy
	local p3x, p3y = ex, ey

	local p1x = p0x + sdx * base_len
	local p1y = p0y + sdy * base_len
	local THRESHOLD = 0.7

	if dist > 0.1 then
		local inv_dist = 1.0 / dist
		local dir_tx = delta_x * inv_dist
		local dir_ty = delta_y * inv_dist
		local dot_start = sdx * dir_tx + sdy * dir_ty
		if dot_start < THRESHOLD then
			local cross_z = sdx * dir_ty - sdy * dir_tx
			local side = (cross_z >= 0) and 1.0 or -1.0
			local intensity = THRESHOLD - dot_start
			local bulge = intensity * math.min(base_len, 220.0 * scale) * 0.75
			p1x = p1x + (-sdy) * (side * bulge)
			p1y = p1y + sdx * (side * bulge)
		end
	end

	local p2x, p2y
	if edx and edy then
		p2x = p3x + edx * base_len
		p2y = p3y + edy * base_len
		if dist > 0.1 then
			local inv_dist = 1.0 / dist
			local dir_fx = -delta_x * inv_dist
			local dir_fy = -delta_y * inv_dist
			local dot_end = edx * dir_fx + edy * dir_fy
			if dot_end < THRESHOLD then
				local cross_z = edx * dir_fy - edy * dir_fx
				local side = (cross_z >= 0) and 1.0 or -1.0
				local intensity = THRESHOLD - dot_end
				local bulge = intensity * math.min(base_len, 220.0 * scale) * 0.75
				p2x = p2x + (-edy) * (side * bulge)
				p2y = p2y + edx * (side * bulge)
			end
		end
	else
		if dist > 0.1 then
			local inv_dist = 1.0 / dist
			p2x = p3x - (delta_x * inv_dist) * (base_len * 0.25)
			p2y = p3y - (delta_y * inv_dist) * (base_len * 0.25)
		else
			p2x, p2y = p3x, p3y
		end
	end

	return p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y
end

-- Скалярное вычисление точки на кубической кривой Безье при параметре t от 0 до 1
local function evaluate_point_xy(p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y, t)
	local u = 1.0 - t
	local tt = t * t
	local uu = u * u
	local uuu = uu * u
	local ttt = tt * t
	local c1 = 3.0 * uu * t
	local c2 = 3.0 * u * tt
	return uuu * p0x + c1 * p1x + c2 * p2x + ttt * p3x,
	uuu * p0y + c1 * p1y + c2 * p2y + ttt * p3y
end

-- Запись одной вершины в потоки буфера меша без создания промежуточных векторов
local function write_vertex_xy(pos_stream, col_stream, v_idx, x, y, z, cr, cg, cb, ca)
	local pi = (v_idx - 1) * 3
	pos_stream[pi + 1] = x
	pos_stream[pi + 2] = y
	pos_stream[pi + 3] = z

	local ci = (v_idx - 1) * 4
	col_stream[ci + 1] = cr
	col_stream[ci + 2] = cg
	col_stream[ci + 3] = cb
	col_stream[ci + 4] = ca
end

-- Построение ортогональной ленты (90° с идеальными углами без наложений) для режима ГОСТ
local function append_ortho_ribbon(pos_stream, col_stream, start_v_idx, sx, sy, sdx, sdy, ex, ey, edx, edy, color, scale, z_layer)
	local pt_count = build_ortho_polyline(sx, sy, sdx, sdy, ex, ey, edx, edy, scale)
	local seg_count = math.min(pt_count - 1, ORTHO_MAX_SEGS)
	local half_thick = math.max(1.5, (M.GOST_THICKNESS * (scale or 1.0)) * 0.5)
	local cr, cg, cb, ca = color.x, color.y, color.z, color.w

	local v = start_v_idx
	if seg_count >= 1 then
		for i = 1, seg_count do
			local dx = clean_ox[i + 1] - clean_ox[i]
			local dy = clean_oy[i + 1] - clean_oy[i]
			local len = math.sqrt(dx * dx + dy * dy)
			if len > 0.0001 then
				seg_dx[i] = dx / len
				seg_dy[i] = dy / len
			else
				seg_dx[i] = 1.0
				seg_dy[i] = 0.0
			end
		end

		for i = 1, seg_count + 1 do
			local ox, oy
			if i == 1 then
				ox = -seg_dy[1] * half_thick
				oy = seg_dx[1] * half_thick
			elseif i == seg_count + 1 then
				ox = -seg_dy[seg_count] * half_thick
				oy = seg_dx[seg_count] * half_thick
			else
				local n1x, n1y = -seg_dy[i - 1], seg_dx[i - 1]
				local n2x, n2y = -seg_dy[i], seg_dx[i]
				local dot = seg_dx[i - 1] * seg_dx[i] + seg_dy[i - 1] * seg_dy[i]
				if math.abs(dot) < 0.01 then
					ox = (n1x + n2x) * half_thick
					oy = (n1y + n2y) * half_thick
				else
					ox = n2x * half_thick
					oy = n2y * half_thick
				end
			end

			local px = clean_ox[i]
			local py = clean_oy[i]
			left_x[i] = px + ox
			left_y[i] = py + oy
			right_x[i] = px - ox
			right_y[i] = py - oy
		end

		for i = 1, seg_count do
			local l0x, l0y = left_x[i], left_y[i]
			local r0x, r0y = right_x[i], right_y[i]
			local l1x, l1y = left_x[i + 1], left_y[i + 1]
			local r1x, r1y = right_x[i + 1], right_y[i + 1]

			write_vertex_xy(pos_stream, col_stream, v,     r0x, r0y, z_layer, cr, cg, cb, ca)
			write_vertex_xy(pos_stream, col_stream, v + 1, r1x, r1y, z_layer, cr, cg, cb, ca)
			write_vertex_xy(pos_stream, col_stream, v + 2, l1x, l1y, z_layer, cr, cg, cb, ca)

			write_vertex_xy(pos_stream, col_stream, v + 3, r0x, r0y, z_layer, cr, cg, cb, ca)
			write_vertex_xy(pos_stream, col_stream, v + 4, l1x, l1y, z_layer, cr, cg, cb, ca)
			write_vertex_xy(pos_stream, col_stream, v + 5, l0x, l0y, z_layer, cr, cg, cb, ca)

			v = v + 6
		end
	end

	local end_v = start_v_idx + ORTHO_MAX_SEGS * 6
	while v < end_v do
		write_vertex_xy(pos_stream, col_stream, v, 0.0, 0.0, z_layer, 0.0, 0.0, 0.0, 0.0)
		v = v + 1
	end

	return end_v
end

-- Построение ленты из треугольников (6 вершин на сегмент, CCW) вдоль сплайна Безье
local function append_wire_ribbon(pos_stream, col_stream, start_v_idx, sx, sy, sdx, sdy, ex, ey, edx, edy, color, scale, z_layer)
	local p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y = get_control_points_xy(sx, sy, sdx, sdy, ex, ey, edx, edy, scale)
	local half_thick = math.max(2.0, (M.THICKNESS * (scale or 1.0)) * 0.5)
	local segs = M.SEGMENTS
	local inv_segs = 1.0 / segs

	for i = 0, segs do
		local t = i * inv_segs
		pts_x[i], pts_y[i] = evaluate_point_xy(p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y, t)
	end

	for i = 0, segs - 1 do
		local dx = pts_x[i + 1] - pts_x[i]
		local dy = pts_y[i + 1] - pts_y[i]
		local len = math.sqrt(dx * dx + dy * dy)
		if len > 0.0001 then
			local inv_len = 1.0 / len
			seg_dx[i] = dx * inv_len
			seg_dy[i] = dy * inv_len
		else
			seg_dx[i] = sdx
			seg_dy[i] = sdy
		end
	end

	for i = 0, segs do
		local nx, ny
		if i == 0 then
			nx = -sdy
			ny = sdx
		elseif i == segs then
			local efx = edx and (-edx) or seg_dx[segs - 1]
			local efy = edy and (-edy) or seg_dy[segs - 1]
			nx = -efy
			ny = efx
		else
			local adx = seg_dx[i - 1] + seg_dx[i]
			local ady = seg_dy[i - 1] + seg_dy[i]
			local alen = math.sqrt(adx * adx + ady * ady)
			if alen > 0.0001 then
				local inv_a = 1.0 / alen
				adx = adx * inv_a
				ady = ady * inv_a
			else
				adx = seg_dx[i]
				ady = seg_dy[i]
			end
			nx = -ady
			ny = adx
		end

		local px = pts_x[i]
		local py = pts_y[i]
		left_x[i] = px + nx * half_thick
		left_y[i] = py + ny * half_thick
		right_x[i] = px - nx * half_thick
		right_y[i] = py - ny * half_thick
	end

	local cr, cg, cb, ca = color.x, color.y, color.z, color.w
	local v = start_v_idx
	for i = 0, segs - 1 do
		local l0x, l0y = left_x[i], left_y[i]
		local r0x, r0y = right_x[i], right_y[i]
		local l1x, l1y = left_x[i + 1], left_y[i + 1]
		local r1x, r1y = right_x[i + 1], right_y[i + 1]

		write_vertex_xy(pos_stream, col_stream, v,     r0x, r0y, z_layer, cr, cg, cb, ca)
		write_vertex_xy(pos_stream, col_stream, v + 1, r1x, r1y, z_layer, cr, cg, cb, ca)
		write_vertex_xy(pos_stream, col_stream, v + 2, l1x, l1y, z_layer, cr, cg, cb, ca)

		write_vertex_xy(pos_stream, col_stream, v + 3, r0x, r0y, z_layer, cr, cg, cb, ca)
		write_vertex_xy(pos_stream, col_stream, v + 4, l1x, l1y, z_layer, cr, cg, cb, ca)
		write_vertex_xy(pos_stream, col_stream, v + 5, l0x, l0y, z_layer, cr, cg, cb, ca)

		v = v + 6
	end

	return v
end

-- Централизованная отрисовка всех проводов (вызывается ровно 1 раз за кадр из board.script)
function M.render_all()
	local is_gost = (M.view_mode == "gost")
	local theme = M.THEME_COLORS[M.theme_mode] or M.THEME_COLORS.dark
	local wire_color = is_gost and theme.gost_wire or theme.wire
	local preview_color_default = is_gost and theme.gost_preview or theme.preview

	local valid_count = 0
	for idx = 1, #M.connections do
		local conn = M.connections[idx]
		local from_comp = M.pins[conn.from_key]
		local to_comp = M.pins[conn.to_key]
		if from_comp and to_comp then
			valid_count = valid_count + 1
			local fp = from_comp[conn.from_pin]
			local tp = to_comp[conn.to_pin]
			local avg_scale = ((from_comp.scale or 1.0) + (to_comp.scale or 1.0)) * 0.5

			local mid_lx, mid_ly
			if is_gost then
				local cnt = build_ortho_polyline(fp.x, fp.y, fp.dx, fp.dy, tp.x, tp.y, tp.dx, tp.dy, avg_scale)
				mid_lx, mid_ly = get_ortho_midpoint(cnt)
			else
				local p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y = get_control_points_xy(
					fp.x, fp.y, fp.dx, fp.dy, tp.x, tp.y, tp.dx, tp.dy, avg_scale
				)
				mid_lx, mid_ly = evaluate_point_xy(p0x, p0y, p1x, p1y, p2x, p2y, p3x, p3y, 0.5)
			end
			local mid_wx, mid_wy = M.local_to_world(mid_lx, mid_ly)

			local pin_key = get_pin_key(conn.from_key, conn.from_pin)
			local node_id = M.circuit_results.pin_nodes[pin_key]
			local wire_info
			if M.circuit_results.is_solved and node_id ~= nil and M.circuit_results.potentials[node_id] ~= nil then
				wire_info = string.format("W#%d [Node %d] Phi=%.2fV", idx, node_id, M.circuit_results.potentials[node_id])
			else
				wire_info = string.format("W#%d [Node %s] (Open)", idx, tostring(node_id or "?"))
			end

			M.draw_debug_text(wire_info, mid_wx - 45, mid_wy + 10)
		end
	end

	if not M.mesh_dirty then
		return
	end
	M.mesh_dirty = false

	local preview_count = 0
	for _ in pairs(M.previews) do
		preview_count = preview_count + 1
	end

	local total_wires = valid_count + preview_count
	if total_wires == 0 then
		if M.mesh_id and M.mesh_enabled then
			msg.post(M.mesh_id, "disable")
			M.mesh_enabled = false
		end
		return
	end

	if not M.mesh_id then
		M.mesh_id = factory.create("/wire_manager#factory", ZERO_VEC, IDENTITY_QUAT, {}, ONE_VEC)
		msg.post(M.mesh_id, "set_parent", { parent_id = hash("/board"), keep_world_transform = 0 })
		local mesh_url = msg.url(nil, M.mesh_id, "mesh")
		M.mesh_res = go.get(mesh_url, "vertices")
		M.mesh_enabled = true
	elseif not M.mesh_enabled then
		msg.post(M.mesh_id, "enable")
		M.mesh_enabled = true
	end

	local segs_per_wire = is_gost and ORTHO_MAX_SEGS or M.SEGMENTS
	local needed_vertices = total_wires * segs_per_wire * 6
	if not M.buf or M.buf_vertex_count ~= needed_vertices then
		M.buf = buffer.create(needed_vertices, {
			{ name = hash("position"), type = buffer.VALUE_TYPE_FLOAT32, count = 3 },
			{ name = hash("color"),    type = buffer.VALUE_TYPE_FLOAT32, count = 4 }
		})
		M.buf_vertex_count = needed_vertices
	end

	local pos_stream = buffer.get_stream(M.buf, hash("position"))
	local col_stream = buffer.get_stream(M.buf, hash("color"))

	local ribbon_fn = is_gost and append_ortho_ribbon or append_wire_ribbon
	local v_idx = 1

	for idx = 1, #M.connections do
		local conn = M.connections[idx]
		local from_comp = M.pins[conn.from_key]
		local to_comp = M.pins[conn.to_key]
		if from_comp and to_comp then
			local fp = from_comp[conn.from_pin]
			local tp = to_comp[conn.to_pin]
			local avg_scale = ((from_comp.scale or 1.0) + (to_comp.scale or 1.0)) * 0.5
			v_idx = ribbon_fn(pos_stream, col_stream, v_idx, fp.x, fp.y, fp.dx, fp.dy, tp.x, tp.y, tp.dx, tp.dy, wire_color, avg_scale, 0.02)
		end
	end

	for _, prev in pairs(M.previews) do
		local p_col = prev.color or preview_color_default
		v_idx = ribbon_fn(pos_stream, col_stream, v_idx, prev.sx, prev.sy, prev.sdx, prev.sdy, prev.ex, prev.ey, prev.edx, prev.edy, p_col, prev.scale, 0.03)
	end

	resource.set_buffer(M.mesh_res, M.buf)
end

return M