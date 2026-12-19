shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;

group_uniforms Retro_Post;
// Number of steps per RGB channel (16 = crunchy 90s look, 32 = subtle banding)
uniform float color_levels : hint_range(4.0, 64.0, 1.0) = 24.0;
// Strength of the 4x4 Bayer ordered dither
uniform float dither_strength : hint_range(0.0, 1.5, 0.01) = 0.75;
// Scale of dither pixels (1.0 = match native/viewport pixel size, 2.0 = chunkier)
uniform float dither_pixel_scale : hint_range(1.0, 4.0, 1.0) = 1.0;
// Faint animated analog grain over flat walls and shadows
uniform float grain_strength : hint_range(0.0, 0.15, 0.005) = 0.025;
// Optional slight contrast punch to keep blacks deep
uniform float contrast : hint_range(0.8, 1.4, 0.01) = 1.05;

// 4x4 Bayer matrix normalized to [-0.5, +0.5]
float bayer4x4(vec2 pos) {
	int x = int(mod(pos.x, 4.0));
	int y = int(mod(pos.y, 4.0));
	int index = x + y * 4;
	float matrix[16] = float[16](
		 0.0,  8.0,  2.0, 10.0,
		12.0,  4.0, 14.0,  6.0,
		 3.0, 11.0,  1.0,  9.0,
		15.0,  7.0, 13.0,  5.0
	);
	return (matrix[index] / 16.0) - 0.5;
}

// Fast pseudo-random static grain
float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	vec3 col = texture(screen_tex, SCREEN_UV).rgb;

	// Slight contrast push
	col = (col - 0.5) * contrast + 0.5;

	// Compute 4x4 Bayer threshold scaled to 1 color step
	vec2 px = floor(FRAGCOORD.xy / dither_pixel_scale);
	float dither = bayer4x4(px) * dither_strength / color_levels;

	// Apply dither BEFORE quantizing so gradients break into ordered crosshatch
	col = clamp(col + dither, 0.0, 1.0);
	col = floor(col * color_levels + 0.5) / color_levels;

	// Very faint animated film grain (stepped ~15 fps feel via quantizing TIME)
	float t = floor(TIME * 15.0);
	float grain = (hash(px + t) - 0.5) * grain_strength;
	col = clamp(col + grain, 0.0, 1.0);

	COLOR = vec4(col, 1.0);
}
