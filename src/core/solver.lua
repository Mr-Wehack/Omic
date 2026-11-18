-- src/core/solver.lua
-- Математический решатель электрических цепей постоянного тока на базе MNA
-- (Модифицированный метод узловых потенциалов).
local matrix = require("src.core.matrix")

local M = {}

--- Решает электрическую цепь, состоящую из резисторов, источников тока и источников напряжения
-- @param nodes_count integer: количество узлов (исключая базовый узел Земли 0)
-- @param components table: список элементов схемы:
--        Резистор:            { key = ..., type = "resistor",       n1 = 1, n2 = 2, r = 100 }
--        Источник тока:       { key = ..., type = "current_source", n1 = 1, n2 = 2, i = 2.0 } (ток от n1 к n2)
--        Источник напряжения: { key = ..., type = "voltage_source", n1 = 1, n2 = 2, v = 10.0 } (n1 = минус, n2 = плюс)
-- @return table|nil, table|nil: таблица потенциалов узлов { [0] = 0, [1] = phi1, ... }
--                               и таблица токов через источники напряжения { [key] = current }
function M.solve_circuit(nodes_count, components)
	-- Собираем список источников напряжения — каждый добавляет 1 дополнительное уравнение в MNA
	local voltage_sources = {}
	for _, comp in ipairs(components) do
		if comp.type == "voltage_source" then
			table.insert(voltage_sources, comp)
		end
	end

	local vs_count = #voltage_sources
	local dim = nodes_count + vs_count

	if dim < 1 then
		return { [0] = 0 }, {}
	end

	-- Инициализируем расширенную матрицу MNA размером (dim x dim) и вектор правых частей B
	local a = {}
	local b = {}
	for i = 1, dim do
		a[i] = {}
		for j = 1, dim do
			a[i][j] = 0.0
		end
		b[i] = 0.0
	end

	-- Заполнение блока проводимостей и вектора источников тока
	for _, comp in ipairs(components) do
		if comp.type == "resistor" then
			-- Защита от нулевого или отрицательного сопротивления
			if not comp.r or comp.r <= 0 then
				return nil, nil
			end

			local g = 1.0 / comp.r
			local u = comp.n1
			local v = comp.n2

			if u > 0 then
				a[u][u] = a[u][u] + g
			end
			if v > 0 then
				a[v][v] = a[v][v] + g
			end
			if u > 0 and v > 0 then
				a[u][v] = a[u][v] - g
				a[v][u] = a[v][u] - g
			end

		elseif comp.type == "current_source" then
			-- Источник тока направлен от n1 к n2: из n1 вытекает (-I), в n2 втекает (+I)
			if comp.n1 > 0 then
				b[comp.n1] = b[comp.n1] - comp.i
			end
			if comp.n2 > 0 then
				b[comp.n2] = b[comp.n2] + comp.i
			end
		end
	end

	-- Заполнение уравнений для идеальных источников напряжения:
	-- Неизвестная I_k — ток внутри источника от n1 (-) к n2 (+), втекающий в узел n2
	-- Уравнение напряжения: phi(n2) - phi(n1) = E
	for k, vs in ipairs(voltage_sources) do
		local row = nodes_count + k
		local u = vs.n1 -- Минус (-)
		local v = vs.n2 -- Плюс (+)

		if u > 0 then
			a[u][row] = a[u][row] + 1.0
			a[row][u] = a[row][u] - 1.0
		end
		if v > 0 then
			a[v][row] = a[v][row] - 1.0
			a[row][v] = a[row][v] + 1.0
		end

		b[row] = vs.v or 0.0
	end

	-- Решаем систему методом Гаусса
	local solution = matrix.solve_gauss(a, b)
	if not solution then
		return nil, nil
	end

	-- Извлекаем потенциалы узлов (узел 0 всегда имеет потенциал 0 В)
	local potentials = { [0] = 0.0 }
	for i = 1, nodes_count do
		potentials[i] = solution[i]
	end

	-- Извлекаем токи, протекающие через источники напряжения
	local vs_currents = {}
	for k, vs in ipairs(voltage_sources) do
		local cur = solution[nodes_count + k] or 0.0
		if vs.key then
			vs_currents[vs.key] = cur
		end
		vs_currents[k] = cur
	end

	return potentials, vs_currents
end

--- Рассчитывает напряжение, модуль тока и направленный ток для конкретного двухполюсника
-- @param comp table: элемент цепи
-- @param potentials table: вычисленные потенциалы узлов
-- @param vs_currents table|nil: вычисленные токи источников напряжения
-- @return number, number, number: напряжение (В), модуль тока (А), ток со знаком от n1 к n2 (А)
function M.get_branch_values(comp, potentials, vs_currents)
	local v1 = potentials[comp.n1] or 0.0
	local v2 = potentials[comp.n2] or 0.0
	local voltage = math.abs(v2 - v1)
	local signed_current = 0.0

	if comp.type == "resistor" and comp.r and comp.r > 0 then
		-- По закону Ома ток течёт от большего потенциала к меньшему (от n1 к n2 при v1 > v2)
		signed_current = (v1 - v2) / comp.r
	elseif comp.type == "current_source" then
		signed_current = comp.i or 0.0
	elseif comp.type == "voltage_source" then
		if vs_currents and comp.key then
			signed_current = vs_currents[comp.key] or 0.0
		end
	end

	return voltage, math.abs(signed_current), signed_current
end

return M