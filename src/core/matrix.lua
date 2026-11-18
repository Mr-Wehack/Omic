-- src/core/matrix.lua
-- Решение СЛАУ методом Гаусса с частичным выбором главного элемента.
-- Устойчиво работает с нулями на главной диагонали (критично для MNA с источниками напряжения).

local M = {}

local EPSILON = 1e-12

-- Решает систему A * x = B методом Гаусса с выбором главного элемента по столбцу
function M.solve_gauss(a, b)
	local n = #b
	if n == 0 then
		return {}
	end

	-- Создаём рабочие копии матрицы A и вектора B, чтобы не менять исходные таблицы
	local mat = {}
	local rhs = {}
	for i = 1, n do
		mat[i] = {}
		local row_src = a[i]
		local row_dst = mat[i]
		for j = 1, n do
			row_dst[j] = row_src[j] or 0.0
		end
		rhs[i] = b[i] or 0.0
	end

	-- Прямой ход (приведение к верхнетреугольному виду)
	for col = 1, n do
		-- Ищем строку с максимальным по модулю элементом в текущем столбце
		local pivot_row = col
		local max_val = math.abs(mat[col][col])
		for row = col + 1, n do
			local val = math.abs(mat[row][col])
			if val > max_val then
				max_val = val
				pivot_row = row
			end
		end

		-- Если главный элемент близок к нулю, матрица вырождена (КЗ источника напряжения или обрыв)
		if max_val < EPSILON then
			return nil
		end

		-- Переставляем строки при необходимости
		if pivot_row ~= col then
			mat[col], mat[pivot_row] = mat[pivot_row], mat[col]
			rhs[col], rhs[pivot_row] = rhs[pivot_row], rhs[col]
		end

		local pivot_val = mat[col][col]
		local pivot_r = mat[col]

		-- Обнуляем элементы ниже главной диагонали
		for row = col + 1, n do
			local cur_r = mat[row]
			local factor = cur_r[col] / pivot_val
			if math.abs(factor) > EPSILON then
				cur_r[col] = 0.0
				for j = col + 1, n do
					cur_r[j] = cur_r[j] - factor * pivot_r[j]
				end
				rhs[row] = rhs[row] - factor * rhs[col]
			end
		end
	end

	-- Обратный ход (вычисление неизвестных)
	local x = {}
	for i = n, 1, -1 do
		local sum = rhs[i]
		local cur_r = mat[i]
		for j = i + 1, n do
			sum = sum - cur_r[j] * x[j]
		end
		x[i] = sum / cur_r[i]
	end

	return x
end

-- Совместимость со старыми вызовами: перенаправляем на метод Гаусса
function M.solve_cramer(a, b)
	return M.solve_gauss(a, b)
end

return M