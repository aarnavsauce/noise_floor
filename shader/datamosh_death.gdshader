shader_type canvas_item;

uniform sampler2D frozen_frame : filter_nearest, repeat_enable;
uniform float progress : hint_range(0.0, 1.0) = 0.0; // 0 = clean freeze, 1 = heavy smear
uniform float block_size : hint_range(4.0, 64.0, 1.0) = 24.0; // Macro-block pixel size
uniform float smear_strength : hint_range(0.0, 0.5) = 0.18;
uniform float glitch_red : hint_range(0.0, 1.0) = 0.35;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	// Quantize UV into macro-blocks
	vec2 tex_size = vec2(textureSize(frozen_frame, 0));
	vec2 blocks = tex_size / block_size;
	vec2 block_id = floor(UV * blocks);

	// Step time at ~12 fps so blocks jump in crunchy digital bursts
	float step_t = floor(TIME * 12.0);
	float rnd = hash21(block_id + step_t * 0.17);
	float rnd2 = hash21(block_id * 1.7 - step_t * 0.31);

	// Only displace a subset of blocks early on; nearly all by progress = 1.0
	float active_mask = step(1.0 - progress * 1.15, rnd);

	// Simulated P-frame motion vector (drags frozen pixels sideways & slightly down)
	vec2 motion_vec = vec2(
		(rnd - 0.35) * 2.0,
		(rnd2 - 0.25) * 1.2
	) * smear_strength * progress * active_mask;

	// Horizontal tear lines
	float row_id = floor(UV.y * 40.0);
	float row_glitch = step(0.92 - progress * 0.25, hash21(vec2(row_id, step_t)));
	motion_vec.x += (hash21(vec2(row_id + 5.0, step_t)) - 0.5) * 0.15 * row_glitch * progress;

	vec2 displaced_uv = clamp(UV - motion_vec, 0.0, 1.0);
	vec3 col = texture(frozen_frame, displaced_uv).rgb;

	// Subtle chromatic split & red diagnostic tint as the buffer corrupts
	float r = texture(frozen_frame, clamp(displaced_uv + vec2(0.012 * progress, 0.0), 0.0, 1.0)).r;
	col.r = mix(col.r, r, progress);
	col = mix(col, vec3(col.r * 1.35, col.g * 0.15, col.b * 0.15), glitch_red * progress * active_mask);

	// Darken right before the hard cutaway to KIA
	col *= mix(1.0, 0.35, smoothstep(0.75, 1.0, progress));

	COLOR = vec4(col, 1.0);
}
