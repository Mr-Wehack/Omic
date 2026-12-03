#version 140

in vec2 var_uv;
out vec4 out_fragColor;

uniform fs_uniforms
{
	vec4 u_screen;      // xy = реальный размер окна, zw = базовое разрешение проекта
	vec4 u_board;       // xy = позиция стола /board, z = масштаб стола, w = шаг мелкой сетки
	vec4 u_bg_color;    // цвет фона
	vec4 u_minor_color; // цвет и прозрачность мелкой сетки
	vec4 u_major_color; // цвет и прозрачность крупной сетки (каждые 5 клеток)
};

void main()
{
	// Переводим UV экрана в локальные координаты стола /board
	vec2 world_pos = var_uv * u_screen.xy - (u_screen.xy - u_screen.zw) * 0.5;
	float scale = max(u_board.z, 0.0001);
	vec2 local_pos = (world_pos - u_board.xy) / scale;

	// Расстояние в экранных пикселях до ближайшей линии мелкой сетки
	float minor_step = max(u_board.w, 1.0);
	vec2 minor_dist = abs(fract(local_pos / minor_step + 0.5) - 0.5) * minor_step * scale;
	float minor_line = 1.0 - smoothstep(0.45, 1.25, min(minor_dist.x, minor_dist.y));

	// Плавно скрываем мелкую сетку при сильном отдалении, чтобы не рябило
	float minor_fade = smoothstep(0.22, 0.55, scale);

	// Крупная сетка (шаг в 5 раз больше мелкой)
	float major_step = minor_step * 5.0;
	vec2 major_dist = abs(fract(local_pos / major_step + 0.5) - 0.5) * major_step * scale;
	float major_line = 1.0 - smoothstep(0.65, 1.55, min(major_dist.x, major_dist.y));

	// Смешиваем фон, мелкую и крупную сетки
	vec3 col = mix(u_bg_color.rgb, u_minor_color.rgb, minor_line * u_minor_color.a * minor_fade);
	col = mix(col, u_major_color.rgb, major_line * u_major_color.a);

	out_fragColor = vec4(col, 1.0);
}