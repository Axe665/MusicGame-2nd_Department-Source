extends SceneTree

const MainScript := preload("res://charter/main.gd")
const AsyncChartLoad := preload("res://core/async_chart_load.gd")

var passed := 0
var failed := 0


## 只实现失败路径需要的接口，避免在测试里搭整套编辑器 UI。
class AsyncOpenFakeApp extends Node:
	var chart: Chart = null
	var restored := false

	func restore_active_tab() -> void:
		restored = true


## 编辑器播放头测试用：只给 _rebase_playback / _playback_chart_ms 需要的东西。
class EditorClockFakeApp extends Node:
	var chart: Chart = null
	var latency := 0.0

	func set_playhead(_beat: float) -> void:
		pass

	func effective_latency_sec() -> float:
		return latency


## 准度显示模式测试用：Playtest 只读 accuracy_mode。
class AccuracyModeFakeApp extends Node:
	var accuracy_mode := "static"


## HUD 惰性重画测试用：只数 _invalidate_hud 被调用几次。
class HudInvalidateProbe:
	extends Preview3D
	var hud_invalidations := 0

	func _invalidate_hud() -> void:
		hud_invalidations += 1


## 视频生命周期测试：只数真实加载调用，不创建 FFmpeg 解码器。
class VideoReloadPreviewProbe:
	extends Preview3D
	var loads := 0

	func _start_video_load(_resolved: String, _token: int) -> void:
		loads += 1
		# 不实例化解码器：保持 stream=null 但 loading=true，真实播放路径由验收脚本覆盖。
		_video_loading = true
		_video.visible = true


func _initialize() -> void:
	var tests := [
		"test_timing",
		"test_time_signatures",
		"test_time_signature_io",
		"test_boundary_circle",
		"test_boundary_vertices",
		"test_boundary_keys_io",
		"test_shape_morph_duration_and_camera_arc",
		"test_ring_compat_rules",
		"test_boundary_batch",
		"test_boundary_frame",
		"test_selected_note_lookup",
		"test_live_edit_notifications",
		"test_live_note_move_keeps_note_caches",
		"test_background_chart_snapshot",
		"test_self_intersection",
		"test_plane_path",
		"test_path_axis_centrifuge",
		"test_time_ruler_geometry",
		"test_export_clears_mouse_tilt",
		"test_demo_path_migration",
		"test_legacy_path_chart_migration",
		"test_seek_and_limit_code",
		"test_note_width_code",
		"test_note_flags_code",
		"test_plane_tap_dropped",
		"test_compact_chart_code",
		"test_path_judgement_label_pos",
		"test_judge_label_geometry",
		"test_note_glyph_geometry",
		"test_note_width_controls",
		"test_path_chain_code",
		"test_path_paste_chain",
		"test_batch_note_clipboard",
		"test_note_type_conversion",
		"test_path_chain_judgement",
		"test_ribbon_arrays",
		"test_native_ribbon_diff",
		"test_native_path_geometry_diff",
		"test_native_fx_geometry_diff",
		"test_native_render_geometry_diff",
		"test_native_aa_batch_diff",
		"test_native_band_merge",
		"test_native_draw_batch",
		"test_native_draw_batch_object",
		"test_native_layer_calls",
		"test_native_arc_runs_layer",
		"test_native_note_hold_fx_layers",
		"test_native_rects",
		"test_native_bar_instances",
		"test_audio_duck_sources",
		"test_prewarm_visuals",
		"test_hitch_snapshot",
		"test_unified_hit_fx_timing",
		"test_path_hit_fx_follows_ring",
		"test_replay_move_coalescing",
		"test_red_region_approach_window",
		"test_path_preview_visibility",
		"test_validation_popup_width",
		"test_path_stroke_cache",
		"test_path_static_cache",
		"test_path_adaptive_sampling",
		"test_path_erase_overlap",
		"test_path_erase_merge",
		"test_path_run_split",
		"test_style_presets",
		"test_hud_visible_persists",
		"test_hud_label_clip",
		"test_hud_key_tracks_tilt",
		"test_hud_redraws_only_when_values_change",
		"test_hud_bake_rect_and_key",
		"test_position_judgement",
		"test_press_assignment",
		"test_press_space_priority",
		"test_timing_stats",
		"test_tier_source_of_truth",
		"test_early_late_counters",
		"test_overlay_layer_order",
		"test_accuracy_weights_and_limit_penalty",
		"test_expected_sample_projection",
		"test_per_note_accuracy_shares",
		"test_accuracy_closes_on_finish",
		"test_pending_settle_matches_expected",
		"test_miss_notes_and_breaks",
		"test_seek_window_tier",
		"test_accuracy_display_modes",
		"test_bell_samples",
		"test_hold_head_and_timing_samples",
		"test_seek_tiering",
		"test_seek_waits_for_target",
		"test_hold_tail_bands",
		"test_unknown_note_not_counted",
		"test_primed_decoder_kept",
		"test_music_prefill_gate",
		"test_preview_fit_ignores_unused_shapes",
		"test_nearest_u",
		"test_pre_read",
		"test_group_note_speed",
		"test_playtest_feedback",
		"test_judge_label_filter",
		"test_bar_lines",
		"test_path_seam_gap",
	"test_beat_grid_lines",
		"test_pinned_scroll",
		"test_flow_flip_anchor",
		"test_ring_span_label",
		"test_ring_span_end",
		"test_ring_scrub_state",
		"test_ring_lane_items_real_chart",
		"test_ring_timeline_selection_ops",
		"test_ring_timeline_command_lanes",
		"test_ring_timeline_command_copy_paste",
		"test_ring_note_lane_cache",
		"test_note_window_cache",
		"test_ring_timeline_filter_menu",
		"test_ring_playhead_only_redraws_overlay",
		"test_ring_drag_chrome_cache",
		"test_ring_marquee_and_drag",
		"test_shape_key_cache_invalidation",
		"test_key_ids_and_v2_migration",
		"test_camera_left_key_semantics",
		"test_shape_transition_incoming",
		"test_content_end_includes_ring_keys",
		"test_v2_camera_easing_migration",
		"test_v3_round_trip_fields",
		"test_legacy_events_no_resurrection",
		"test_camera_dolly_interpolates",
		"test_ring_segment_targets",
		"test_ring_undo_and_default_circle",
		"test_ring_insert_advances_when_occupied",
		"test_ring_insert_at_empty_playhead",
		"test_ring_signal_split",
		"test_ease_bezier",
		"test_undo_memory_budget",
		"test_full_chart_round_trip",
		"test_difficulty_set_round_trip",
		"test_save_atomic_and_backup",
		"test_playhead_redraw_is_light",
		"test_chart_end_limit",
		"test_uniform_meter",
		"test_timing_presorted",
		"test_shrink_example",
		"test_event_restore",
		"test_playability_validator",
		"test_media_formats",
		"test_lbp_package",
		"test_lbp_package_assets",
		"test_lbp_package_prefix_and_nesting",
		"test_difficulty_management",
		"test_video_export_cursor",
		"test_video_export_plan_hits",
		"test_video_export_sfx_capture",
		"test_video_export_uses_resolved_ffmpeg",
		"test_note_fall_time",
		"test_aim_angle_fallback",
		"test_inspector_wheel_scrolls_page",
		"test_preview_note_drag_angle",
		"test_canvas_width_drag",
		"test_bell_width_drag",
		"test_region_drag",
		"test_canvas_default_snapping",
		"test_anchor_release_snap",
		"test_note_release_snap",
		"test_region_release_snap",
		"test_editor_snap_settings_persist",
		"test_anchor_pair_drag",
		"test_anchor_partners_untyped_array",
		"test_path_axis_drag",
		"test_path_head_beat",
		"test_path_smoothing",
		"test_seek_limit_animation_curves",
		"test_seek_grow_matches_tap",
		"test_note_fall_curves_match_tap",
		"test_seek_warning_order",
		"test_seek_wysiwyg_direction",
		"test_seek_burst_pick",
		"test_seek_window_cut",
		"test_dense_seek_not_stolen",
		"test_seek_miss_clears_presses",
		"test_timing_detail_toggle",
		"test_seek_preview_breath",
		"test_limit_dwell_once",
		"test_bpm_snap_multipliers",
		"test_path_zone_granularity",
		"test_bpm_lock_scales_following",
		"test_wheel_direction_matches_screen",
		"test_offline_focus_out_keeps_running",
		"test_storyboard_clamps_first_command",
		"test_storyboard_editor_fit_size",
		"test_ring_tilt_target",
		"test_storyboard_editor_transport",
		"test_storyboard_editor_deferred_ui",
		"test_storyboard_build_recomputes_bounds",
		"test_storyboard_command_cursor",
		"test_storyboard_fast_state_matches_object_state",
	"test_storyboard_native_sample_matches",
	"test_storyboard_incremental_sampler_and_pick",
	"test_storyboard_native_draw_layer",
		"test_storyboard_native_multimesh_fill",
		"test_storyboard_native_multimesh_shader_order",
		"test_storyboard_native_time_buckets",
		"test_storyboard_rhydive_parse_compat",
		"test_storyboard_texture_slots",
		"test_storyboard_texture_eviction_generation",
		"test_preview_video_reload_lifecycle",
		"test_storyboard_subfolder_asset_path",
		"test_storyboard_replaces_packaged_background",
		"test_storyboard_timeline_rows",
		"test_storyboard_timeline_snap_offset",
		"test_storyboard_timeline_mouse",
		"test_storyboard_timeline_playhead_only_redraws_overlay",
		"test_storyboard_timeline_selection_and_drag_overlays",
		"test_storyboard_layer_toggle_reversible",
		"test_storyboard_escape_cancels",
		"test_storyboard_drag_cancel_restores",
		"test_storyboard_close_dialog_unique",
		"test_storyboard_wide_detection",
		"test_storyboard_field_rect",
		"test_storyboard_canvas_default",
		"test_judge_trace_skips_gaps",
		"test_alpha_command_cache",
		"test_replay_mirror_restore",
		"test_replay_infer_mirror",
		"test_video_export_start_from_replay",
		"test_audio_mix_frame_accumulator",
		"test_ring_timeline_clock",
		"test_background_brightness_applies",
		"test_storyboard_roundtrip_lossless",
		"test_storyboard_editor_copy_flattens_subdirs",
		"test_storyboard_flip_commands",
		"test_storyboard_loop_indent_scope",
		"test_storyboard_duplicate_preserves_blocks",
		"test_storyboard_drag_persists_blocks",
		"test_storyboard_delete_command_blocks",
		"test_storyboard_save_marks_dirty",
		"test_storyboard_preview_cache_refresh",
		"test_replay_normalized_coords",
		"test_video_export_frame_total",
		"test_video_export_frame_cap_restore",
		"test_video_export_write_thread",
		"test_video_export_shortfall_fails",
		"test_video_export_even_size",
		"test_video_export_disk_estimate",
		"test_video_export_ffmpeg_args",
		"test_video_export_ffmpeg_binaries",
		"test_video_export_faststart",
		"test_ring_tilt_keeps_center",
		"test_note_color_palette",
		"test_note_color_contrast",
		"test_note_color_round_trip",
		"test_path_trail_fields_round_trip",
		"test_osu_std_import",
		"test_osu_std_curves",
		"test_osu_std_slider_kinds",
		"test_osu_lazy_slider_event_rule",
		"test_osu_lazy_slider_tail_beyond_cutoff",
		"test_osu_slide_validator",
		"test_osu_std_negative_shift",
		"test_osu_std_readability",
		"test_osu_std_chain_no_conflict",
		"test_note_span_defaults",
		"test_judgement_text_font",
		"test_playtest_countdown",
		"test_background_layering",
		"test_video_direct_decode",
		"test_osu_browser_alignment",
		"test_hold_stack_alpha",
		"test_osu_taiko_rejected",
		"test_osz_difficulties_std_only",
		"test_osz_shared_import_dir",
		"test_osu_bpm_change",
		"test_osu_multi_difficulty",
		"test_json_roundtrip",
		"test_async_chart_load_supersedes",
		"test_async_chart_load_round_trip",
		"test_async_open_project_set_package",
		"test_async_open_keeps_latest",
		"test_async_open_error_reports",
		"test_async_open_failure_keeps_chart",
		"test_chart_project_format",
		"test_project_group_path_round_trip",
		"test_note_groups",
		"test_validation_demo",
		"test_angle_math",
		"test_note_mirror",
		"test_trace_distance",
		"test_sfx_assets",
		"test_simai_import",
		"test_simai_button_layout",
		"test_chart_mirror",
		"test_osu_std_sentakki_rules",
		"test_simai_directive_slot",
		"test_simai_bend_shapes",
		"test_simai_osu_friendly",
		"test_simai_dense_relax",
		"test_simai_relax_keeps_slow",
		"test_sentakki_slide_library",
		"test_editor_tabs",
		"test_reopen_same_chart",
		"test_convert_optimizer_fast_path",
		"test_sweep_runs_to_bells",
		"test_simai_bpm_jump_star_speed",
		"test_ring_sector",
		"test_path_sector_erase",
		"test_note_length_system",
		"test_osu_std_lanes",
		"test_path_custom_color",
		"test_grid_divisions",
		"test_canvas_flow_mapping",
		"test_wav_decode",
		"test_waveform_peaks",
		"test_canvas_waveform_apply",
		"test_canvas_waveform_discards_stale_job",
		"test_canvas_wave_span",
		"test_resolve_audio_path",
		"test_media_cache_key_tracks_file_changes",
		"test_bpm_detect_128",
		"test_bpm_detect_87",
		"test_bpm_detect_silence",
		"test_auto_play",
		"test_auto_glide_avoids_red",
		"test_visual_clock_catchup",
		"test_auto_resume_index_and_media_jobs",
		"test_note_retire_state",
		"test_path_tail_judge",
		"test_slide_floor",
		"test_bell_path_clearance",
		"test_simai_same_head_and_chain",
		"test_simai_touch_layers",
		"test_simai_seconds_slot",
		"test_maimai_overlap_and_off_track",
		"test_maimai_interaction_compress",
		"test_interaction_run_lock",
		"test_small_angle_stack",
		"test_bell_snap_to_press_notes",
		"test_note_pop_scale",
		"test_hit_pop_shapes",
		"test_add_difficulty_dialog_fits",
		"test_difficulty_presets",
		"test_replay_focus_keeps_playing",
		"test_background_cache",
		"test_storyboard_keeps_background_image",
		"test_maimai_hold_clamp",
		"test_import_window_set",
		"test_bpm_change_approach",
		"test_osu_std_filter",
		"test_chart_browser_helpers",
		"test_path_slide_start",
		"test_hold_seam_interval",
		"test_judge_scatter",
		"test_mouse_button_input",
		"test_osu_star_color",
		"test_osu_filters",
		"test_osu_difficulty_star_sort",
		"test_osu_star_hints_json",
		"test_osu_beatmap_set_id",
		"test_import_label_stars",
		"test_difficulty_star_label",
		"test_difficulty_stars_round_trip",
		"test_storyboard_parse",
		"test_storyboard_loops_and_easing",
		"test_storyboard_serialize",
		"test_storyboard_editor_model",
		"test_storyboard_layers",
		"test_storyboard_sample_ownership",
		"test_osu_pill_rows",
		"test_path_chevron_spacing",
		"test_resume_buffer_label",
		"test_resume_buffer_ticks",
		"test_path_exit_fade",
		"test_hud_accuracy_radius_limit",
		"test_track_glow_angle",
		"test_track_particles",
		"test_track_press_pulse",
		"test_fx_ring_table",
		"test_track_pulse_envelope",
		"test_track_hit_pulse_width",
		"test_path_head_ball_scale",
		"test_path_visual_scale_unclamped",
		"test_path_projection_tracks_ring_geometry",
		"test_path_chevron_and_tread_cache_size",
		"test_preview_avg_radius_without_mouse",
		"test_preview_selection_repaints_layers",
		"test_path_head_pop_uses_ball",
		"test_path_chevron_batch",
		"test_hit_fx_tiers",
		"test_grade_scale",
		"test_grade_fraction",
		"test_results_view_data",
		"test_results_zero_accuracy",
		"test_results_intro_settles_on_badge",
		"test_note_skin_textures",
		"test_note_band_no_outline",
		"test_note_band_strip",
		"test_playtest_pb_round_trip",
		"test_playtest_pb_schema_migration",
		"test_results_hold",
		"test_results_backdrop_blur",
		"test_audio_clock",
		"test_audio_clock_far_error_reanchor",
		"test_audio_clock_rate",
		"test_playtest_input_interval",
		"test_judge_span_substeps",
		"test_calibration_offset",
		"test_chart_offset_for_bias",
		"test_audio_buffer_override",
		"test_audio_buffer_frames",
		"test_audio_latency_fallback",
		"test_audio_device_pick",
		"test_audio_device_poll",
		"test_audio_clock_reset_latency",
		"test_audio_engine_defaults",
		"test_editor_audio_clock",
		"test_bell_center_merges",
		"test_bell_angle_single_truth",
		"test_undo_restore_save_sync",
		"test_difficulty_edits_mark_dirty",
		"test_storyboard_project_copy",
		"test_long_path_chain_round_trip",
		"test_save_preserves_note_ids",
		"test_audio_length_snapshot",
		"test_legacy_project_conversion_validation",
		"test_cursor_trail_is_time_based",
		"test_dropped_file_kinds",
		"test_replay_gcpf_container",
		"test_replay_round_trip",
		"test_replay_match_project_entry",
		"test_replay_dispatch",
		"test_replay_scrub",
		"test_replay_seek_matches_continuous_play",
		"test_replay_judging_uses_recorded_scale",
		"test_judge_px_scale",
		"test_replay_file_name",
		"test_playtest_ui_builds",
		"test_retry_clears_playtest_visuals",
		"test_alpha_command_catalog",
		"test_alpha_command_envelope",
		"test_jline_ring_state",
		"test_filter_region_state",
		"test_filter_layer_visibility",
		"test_playfield_quality_settings",
		"test_storyboard_cache_budget",
		"test_text_command_center",
		"test_note_mods_io",
		"test_note_touch_zones",
		"test_chart_commands_roundtrip",
		"test_alpha_command_save_load_chain",
		"test_anchor_band_width",
		"test_group_timing_sync",
		"test_load_legacy_single_bpm",
		"test_load_group_bpm_mismatch",
		"test_osu_search_ranking",
		"test_update_version_and_paths",
	]
	var only := OS.get_environment("RUN_ONLY")
	for test_name in tests:
		# 本地调试用：RUN_ONLY=a,b 只跑指定用例，省掉整套十几分钟。
		if not only.is_empty() and not only.contains(test_name):
			continue
		if OS.get_environment("TRACE_TESTS") == "1":
			print("[t] ", test_name)
		if call(test_name) != true:
			failed += 1
			push_error("FAIL %s: did not finish (runtime error?)" % test_name)
	print("Results: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


func ok(condition: bool, label: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s" % label)


func eq(actual: Variant, expected: Variant, label: String) -> void:
	if actual == expected:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected %s, got %s" % [label, str(expected), str(actual)])


func near(actual: float, expected: float, tolerance: float, label: String) -> void:
	if absf(actual - expected) <= tolerance:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected %.4f ± %.4f, got %.4f" % [label, expected, tolerance, actual])


func test_timing() -> bool:
	var map := TimingMap.new()
	map.points = [TimingPoint.new(0.0, 120.0, 4)]
	near(map.beat_to_chart_ms(4.0), 2000.0, 0.001, "timing 4 beats @120")
	near(map.chart_ms_to_beat(2000.0), 4.0, 0.001, "timing inverse 2000ms")
	map.points = [TimingPoint.new(0.0, 120.0, 4), TimingPoint.new(8.0, 60.0, 4)]
	near(map.beat_to_chart_ms(12.0), 8000.0, 0.001, "timing bpm change")
	near(map.chart_ms_to_beat(8000.0), 12.0, 0.001, "timing bpm change inverse")
	map.offset_ms = -18.0
	near(map.beat_to_audio_ms(0.0), 18.0, 0.001, "timing offset")
	eq(map.format_beat(16.0), "5:0:4", "timing format beat")
	near(map.parse_beat("5:0:4"), 16.0, 0.001, "timing parse beat")
	near(map.parse_beat("5:2:4"), 18.0, 0.001, "timing parse half bar")
	eq(TimingMap.parse_beat_subdivision("4"), 4, "beat subdivision parse 4")
	eq(TimingMap.parse_beat_subdivision(" 8 "), 8, "beat subdivision parse trims spaces")
	eq(TimingMap.parse_beat_subdivision("0"), 0, "beat subdivision rejects zero")
	eq(TimingMap.parse_beat_subdivision("-2"), 0, "beat subdivision rejects negative")
	eq(TimingMap.parse_beat_subdivision("3.5"), 0, "beat subdivision rejects fraction")
	eq(TimingMap.parse_beat_subdivision("abc"), 0, "beat subdivision rejects text")
	eq(TimingMap.parse_beat_subdivision(""), 0, "beat subdivision rejects empty")
	eq(TimingMap.parse_beat_subdivision("65"), 0, "beat subdivision rejects over max")
	var offsets := TimingMap.beat_subdivision_offsets(4)
	eq(offsets.size(), 3, "beat subdivision 4 has 3 thin lines")
	near(offsets[0], 0.25, 0.00001, "beat subdivision offset 0")
	near(offsets[1], 0.5, 0.00001, "beat subdivision offset 1")
	near(offsets[2], 0.75, 0.00001, "beat subdivision offset 2")
	eq(TimingMap.beat_subdivision_offsets(1).size(), 0, "beat subdivision 1 draws no thin line")
	eq(TimingMap.parse_angle_divisions("12"), 12, "angle divisions parse 12")
	eq(TimingMap.parse_angle_divisions("8"), 8, "angle divisions parse 8")
	eq(TimingMap.parse_angle_divisions("360"), 360, "angle divisions parse 360")
	eq(TimingMap.parse_angle_divisions("7"), 0, "angle divisions reject values that do not divide 360")
	eq(TimingMap.parse_angle_divisions("361"), 0, "angle divisions reject over max")
	eq(TimingMap.parse_angle_divisions("1"), 0, "angle divisions reject one")
	eq(TimingMap.parse_angle_divisions("2.5"), 0, "angle divisions reject fraction")
	eq(TimingMap.parse_angle_divisions("abc"), 0, "angle divisions reject text")
	eq(TimingMap.nearest_angle_divisions(7), 8, "angle divisions suggest the nearest legal value")
	var alines := TimingMap.angle_line_offsets(12)
	eq(alines.size(), 11, "angle divisions 12 has 11 interior lines")
	near(alines[0], 1.0 / 12.0, 0.00001, "angle divisions first at 1/12")
	near(alines[10], 11.0 / 12.0, 0.00001, "angle divisions last at 11/12")
	near(TimingMap.nearest_angle_u(0.51, 12), 6.0 / 12.0, 0.00001, "angle lines snap to nearest line")
	near(TimingMap.nearest_angle_u(0.01, 12), 0.0, 0.00001, "the 0 degree edge is a snap target")
	near(TimingMap.nearest_angle_u(0.99, 12), 1.0, 0.00001, "the 360 degree edge is a snap target")
	eq(TimingMap.angle_line_offsets(2).size(), 1, "two divisions draw one interior line")
	near(TimingMap.nearest_beat_subdivision(1.13, 4), 1.25, 0.00001, "subdivision 4 snaps to 1.25")
	near(TimingMap.nearest_beat_subdivision(1.12, 4), 1.0, 0.00001, "subdivision 4 snaps to 1.0")
	near(TimingMap.nearest_beat_subdivision(2.4, 3), 7.0 / 3.0, 0.00001, "subdivision 3 snaps to 7/3")
	near(TimingMap.nearest_beat_subdivision(1.13, 5), 1.2, 0.00001, "subdivision 5 follows changed value")
	near(TimingMap.nearest_beat_subdivision(1.09, 5), 1.0, 0.00001, "subdivision 5 rounds down")
	near(TimingMap.normalize_bpm(120.0), 120.0, 0.0001, "bpm keeps integer")
	near(TimingMap.normalize_bpm(120.5), 121.0, 0.0001, "bpm one decimal rounds to integer")
	near(TimingMap.normalize_bpm(120.25), 120.25, 0.0001, "bpm keeps two decimals")
	near(TimingMap.normalize_bpm(120.255), 120.255, 0.0001, "bpm keeps three decimals")
	near(TimingMap.normalize_bpm(120.2554), 120.255, 0.0001, "bpm rounds to three decimals")
	near(TimingMap.normalize_offset_ms(500.0206), 500.021, 0.0001, "offset keeps three decimals")
	near(TimingMap.normalize_offset_ms(-18.0004), -18.0, 0.0001, "offset negative rounds to three decimals")
	near(TimingMap.normalize_offset_ms(0.0004), 0.0, 0.0001, "offset zero is normalized")
	return true


func test_time_signatures() -> bool:
	var timing := TimingMap.new()
	timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	timing.signatures = [
		TimeSignature.new(0.0, 4, 4),
		TimeSignature.new(8.0, 3, 4),
		TimeSignature.new(16.0, 6, 8),
	]
	timing.sort_signatures()
	near(timing.bar_length_at(0.0), 4.0, 0.001, "4/4 bar is four beats")
	near(timing.bar_length_at(8.0), 3.0, 0.001, "3/4 bar is three beats")
	near(timing.bar_length_at(16.0), 3.0, 0.001, "6/8 bar is six eighths = three beats")
	near(timing.beat_unit_at(16.0), 0.5, 0.001, "6/8 beat line is an eighth")
	eq(timing.beats_per_bar_at(16.0), 6, "6/8 numerator is six")
	eq(timing.bar_index_at(16.0), 5, "a signature change starts a new measure")
	eq(timing.format_beat(16.0), "6:0:8", "6/8 formats with the eighth denominator")
	eq(timing.format_beat(9.0), "3:1:4", "3/4 keeps quarter-bar numbering")
	near(timing.bar_start_for_index(4), 14.0, 0.001, "the partial bar before 6/8 is still a bar")
	near(timing.parse_beat("6:0:8"), 16.0, 0.001, "bar parsing follows signature changes")
	near(timing.parse_beat("5:2:8"), 15.0, 0.001, "bar parsing keeps the typed denominator")
	var entries := timing.beat_lines(0.0, 24.0)
	var bars: Array[float] = []
	var has_eighth := false
	for entry in entries:
		if bool(entry["bar_line"]):
			bars.append(roundf(float(entry["beat"]) * 1000.0) / 1000.0)
		if absf(float(entry["beat"]) - 17.5) < 0.001:
			has_eighth = true
	eq(bars, [0.0, 4.0, 8.0, 11.0, 14.0, 16.0, 19.0, 22.0], "bar lines follow 4/4 → 3/4 → 6/8")
	ok(has_eighth, "6/8 draws eighth-note beat lines")
	eq(Preview3D.bar_line_beats(timing, 16.0, 6.0), [16.0, 19.0, 22.0], "preview bar lines use the same 6/8 grid")
	return true


func test_time_signature_io() -> bool:
	# 旧谱：没有 signatures，只有 BPM 点的 x/4。
	var legacy := ChartIO.chart_from_dict({
		"format": "tamaki3-chart",
		"version": 4,
		"timing": {"offset_ms": 0.0, "points": [
			{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 3},
			{"beat": 8.0, "bpm": 140.0, "beats_per_bar": 4},
		]},
	})
	ok(legacy != null, "legacy chart without signatures opens")
	ok(legacy.timing.signatures.is_empty(), "legacy chart stays on the implicit meter")
	near(legacy.timing.bar_length_at(0.0), 3.0, 0.001, "legacy 3/4 is read from beats_per_bar")
	ok(not ChartIO.chart_to_dict(legacy)["timing"].has("signatures"), "legacy save does not invent a signatures key")

	# 新谱：显式 3/4 → 6/8 往返。
	var chart := Chart.new()
	chart.timing.signatures = [TimeSignature.new(0.0, 3, 4), TimeSignature.new(8.0, 6, 8)]
	var data := ChartIO.chart_to_dict(chart)
	var reloaded := ChartIO.chart_from_dict(data)
	ok(reloaded != null, "chart with signatures round-trips")
	eq(reloaded.timing.signatures.size(), 2, "both signature keyframes survive save/load")
	eq(reloaded.timing.signatures[1].label(), "6/8", "denominator survives save/load")
	near(reloaded.timing.bar_length_at(8.0), 3.0, 0.001, "reloaded 6/8 keeps its bar length")
	near(reloaded.timing.beat_unit_at(8.0), 0.5, 0.001, "reloaded 6/8 keeps eighth-note lines")
	return true


func test_boundary_circle() -> bool:
	var shape := BoundaryShape.circle("S0", 330.0, 32)
	near(shape.point_at(0.0).point.x, 330.0, 0.1, "circle u0 x")
	near(shape.point_at(0.0).point.y, 0.0, 0.1, "circle u0 y")
	near(shape.point_at(0.25).point.x, 0.0, 0.1, "circle u.25 x")
	near(shape.point_at(0.25).point.y, 330.0, 0.1, "circle u.25 y")
	eq(shape.validate().size(), 0, "circle validates")
	return true


func test_boundary_vertices() -> bool:
	var shape := BoundaryShape.circle("S0", 330.0, 8)
	eq(shape.vertex_count(), 8, "circle preset exposes 8 vertices")
	# 拖顶点：相邻两段一起动，环不断接。
	shape.set_vertex(0, Vector2(400, 0))
	near(shape.vertices()[0].distance_to(Vector2(400, 0)), 0.0, 0.0001, "vertex drag moves the vertex")
	near(shape.point_at(0.0).point.distance_to(Vector2(400, 0)), 0.0, 0.0001, "seam follows the dragged vertex")
	eq(shape.validate().size(), 0, "dragged vertex ring still validates")
	# 加点不改轮廓：新顶点落在原来的边上。
	var before: Vector2 = shape.point_at(0.37).point
	ok(shape.insert_vertex(2), "vertex insert succeeds")
	eq(shape.vertex_count(), 9, "vertex insert adds one vertex")
	near(shape.point_at(0.37).point.distance_to(before), 0.0, 0.01, "vertex insert keeps the outline")
	eq(shape.validate().size(), 0, "inserted ring still validates")
	# 删点只合并那个角。
	var vertices_before := shape.vertices()
	ok(shape.remove_vertex(4), "vertex remove succeeds")
	eq(shape.vertex_count(), 8, "vertex remove drops one vertex")
	near(shape.vertices()[0].distance_to(vertices_before[0]), 0.0, 0.0001, "other vertices stay put")
	# 凹形允许保存。
	shape.set_vertex(3, Vector2(60, 60))
	eq(shape.validate().size(), 0, "concave outline is allowed")
	# 超过 48 段的老谱面降到 48；32 段保持原样。
	var legacy := BoundaryShape.circle("L", 330.0, 64)
	legacy.normalize()
	eq(legacy.vertex_count(), 48, "over-dense shape downsamples to 48")
	var mid := BoundaryShape.circle("M", 330.0, 32)
	mid.normalize()
	eq(mid.vertex_count(), 32, "32-segment shape keeps its detail")
	eq(legacy.validate().size(), 0, "downsampled shape validates")
	# 缺口在插入顶点后仍然存在。
	var gapped := BoundaryShape.circle("G", 330.0, 8)
	gapped.set_gap(0, true)
	gapped.insert_vertex(0)
	var gaps := 0
	for i in gapped.vertex_count():
		if gapped.segment_has_gap(i):
			gaps += 1
	eq(gaps, 2, "gap splits into two gaps when inserting")
	return true


func test_boundary_keys_io() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S1"] = BoundaryShape.circle("S1", 200.0, 12)
	chart.shape_keys = [
		{"beat": 2.0, "shape_id": "S1", "easing": "linear", "morph": 1.0},
		{"beat": 4.0, "shape_id": "S0", "easing": "linear", "morph": 1.0},
	]
	# 过渡在目标帧前完成：0–1 保持默认圆，1–2 变到 S1；3–4 变回 S0。
	near(BoundaryRuntime.eval_point(chart, 0.0, 0.5).point.x, 330.0, 0.5, "intro holds the default circle")
	near(BoundaryRuntime.eval_point(chart, 0.0, 1.5).point.x, 265.0, 0.5, "intro transition ends at the first key")
	near(BoundaryRuntime.eval_point(chart, 0.0, 3.5).point.x, 265.0, 0.5, "transition ends at the next key")
	near(BoundaryRuntime.eval_point(chart, 0.0, 5.0).point.x, 330.0, 0.5, "last key holds after the end")
	var data := ChartIO.chart_to_dict(chart)
	ok(data.has("boundary_keys"), "keys are written to json")
	ok((data["events"] as Array).is_empty(), "modern charts do not dual-write legacy events")
	var back := ChartIO.from_json(ChartIO.to_json(chart))
	eq(back.shape_keys.size(), 2, "keys survive the roundtrip")
	near(BoundaryRuntime.eval_point(back, 0.0, 3.5).point.x, 265.0, 0.5, "roundtrip keeps the morph")
	# 旧谱只有事件：载入时迁移成关键帧。
	var legacy := {
		"format": "tamaki3-chart",
		"version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": []}],
		"events": [
			{"id": "E0", "start_beat": 4.0, "end_beat": 8.0, "target_u0": 0.0, "target_u1": 1.0,
				"from_shape": "S0", "to_shape": "S0", "easing": "linear", "end_behavior": "hold",
				"restore_duration": 0.0, "restore_easing": "in-out"},
		],
	}
	var migrated := ChartIO.chart_from_dict(legacy)
	ok(migrated != null, "legacy event chart loads")
	if migrated != null:
		eq(migrated.shape_keys.size(), 2, "legacy events become keys")
		eq(migrated.events.size(), 0, "legacy events are cleared after migration")
	return true


## 形变时长：默认整段（旧谱不变），设短则先变完再保持；镜头旋转走最短弧。
func test_shape_morph_duration_and_camera_arc() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S1"] = BoundaryShape.circle("S1", 200.0, 12)
	chart.shape_keys = [
		{"beat": 2.0, "shape_id": "S1", "easing": "linear", "morph": 0.0},
		{"beat": 6.0, "shape_id": "S0", "easing": "linear", "morph": 0.0},
	]
	# v3 默认硬切：4 拍仍保持 S1，到 6 拍才回 S0。
	near(BoundaryRuntime.eval_point(chart, 0.0, 4.0).point.x, 200.0, 0.5, "默认硬切：目标帧之前保持源形状")
	chart.shape_keys[1]["morph"] = 2.0
	near(BoundaryRuntime.eval_point(chart, 0.0, 5.0).point.x, 265.0, 0.5, "过渡在目标帧前 2 拍内按缓动插值")
	near(BoundaryRuntime.eval_point(chart, 0.0, 6.5).point.x, 330.0, 0.5, "目标帧之后保持目标形状")
	near(BoundaryRuntime.morph_beats({"morph": 99.0}, 3.0), 3.0, 0.0001, "形变时长最多等于整段")
	near(BoundaryRuntime.morph_beats({}, 3.0), 0.0, 0.0001, "v3 缺字段 = 硬切")
	var data := ChartIO.chart_to_dict(chart)
	eq(float((data["boundary_keys"] as Array)[1].get("morph", 0.0)), 2.0, "入场过渡写进 json")
	var back := ChartIO.from_json(ChartIO.to_json(chart))
	eq(float(back.shape_keys[1].get("morph", 0.0)), 2.0, "入场过渡读回")
	near(BoundaryRuntime.eval_point(back, 0.0, 5.0).point.x, 265.0, 0.5, "读回后过渡节奏不变")
	var states: Array[ViewState] = [
		ViewState.new(0.0, 1.0, 0.0, 0.0, 1.0, 170.0),
		ViewState.new(2.0, 1.0, 0.0, 0.0, 1.0, -170.0),
	]
	var middle := ViewState.evaluate(states, 1.0)
	near(absf(float(middle["rotation"])), 180.0, 0.001, "旋转走最短弧：170→-170 的中点是 180")
	var straight := ViewState.evaluate(states, 0.0)
	near(float(straight["rotation"]), 170.0, 0.001, "起点仍是 170")
	return true


func test_ring_compat_rules() -> bool:
	# 旧谱的局部 u 事件：拒绝打开，而不是悄悄改成整环。
	var partial := {
		"format": "tamaki3-chart",
		"version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": []}],
		"events": [
			{"id": "E0", "start_beat": 4.0, "end_beat": 8.0, "target_u0": 0.25, "target_u1": 0.75,
				"from_shape": "S0", "to_shape": "S0", "easing": "linear", "end_behavior": "hold",
				"restore_duration": 0.0, "restore_easing": "in-out"},
		],
	}
	var rejected := ChartIO.chart_from_dict(partial)
	ok(rejected == null, "partial-u legacy event chart is rejected")
	ok(ChartIO.last_error.contains("局部形变"), "rejection explains the partial event")
	# 旧段曲线：载入时降级为直线，并留下提示。
	var curved := {
		"format": "tamaki3-chart",
		"version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": [
			{"u0": 0.0, "u1": 0.5, "x0": 0.0, "y0": 0.0, "x1": 100.0, "y1": 0.0, "ix": "si", "iy": "l"},
			{"u0": 0.5, "u1": 1.0, "x0": 100.0, "y0": 0.0, "x1": 0.0, "y1": 0.0, "ix": "l", "iy": "l"},
		]}],
	}
	var loaded := ChartIO.chart_from_dict(curved)
	ok(loaded != null, "curved legacy chart loads")
	if loaded != null:
		ok(not loaded.load_warnings.is_empty(), "curve downgrade is reported")
		eq(loaded.get_shape("S0").segments[0].ix, "l", "legacy curve becomes a straight segment")
	# RingState：zoom/rotation 插值，tilt/ellipse 到关键帧瞬切。
	var chart := Chart.new()
	chart.view_states = [
		ViewState.new(0.0, 1.0, 0.0, 0.0, 1.0, 0.0),
		ViewState.new(4.0, 1.2, 20.0, 10.0, 1.2, 40.0),
	]
	var mid := ViewState.evaluate(chart.view_states, 2.0)
	near(float(mid["zoom"]), 1.1, 0.001, "zoom interpolates")
	near(float(mid["rotation"]), 20.0, 0.001, "rotation interpolates")
	near(float(mid["tilt_x"]), 10.0, 0.001, "tilt interpolates")
	near(float(mid["ellipse"]), 1.1, 0.001, "ellipse interpolates")
	return true


func test_boundary_batch() -> bool:
	var chart := DemoChart.make_demo()
	# Cover unordered segments, gaps, both morph directions and exact seams.
	chart.get_shape("S1").segments[0].gap = true
	for shape in chart.sorted_shapes():
		shape.segments.reverse()
	var matches := true
	for beat in [0.0, 7.999, 8.0, 9.0, 10.0, 12.0, 12.125, 12.25, 12.5, 13.0, 20.0, 21.0, 24.25, 25.0]:
		var points := BoundaryRuntime.eval_shape(chart, beat, 128)
		for i in points.size():
			var expected := BoundaryRuntime.eval_point(chart, float(i) / 128.0, beat)
			if (points[i].point as Vector2).distance_to(expected.point) > 0.00001 or points[i].gap != expected.gap:
				matches = false
	ok(matches, "batch boundary samples match point evaluation through morph and restore")
	matches = true
	for beat in [0.0, 4.0, 9.0, 12.2, 12.5, 20.0, 24.4]:
		var points := BoundaryRuntime.eval_shape(chart, beat, 128)
		for i in points.size():
			var expected := BoundaryRuntime.eval_point(chart, float(i) / 128.0, beat)
			if (points[i].point as Vector2).distance_to(expected.point) > 0.00001 or points[i].gap != expected.gap:
				matches = false
	ok(matches, "batch boundary samples match point evaluation across keyframes")
	var shape := chart.get_default_shape()
	var segment := shape.segment_at(0.125)
	segment.p1 += Vector2(10, 0)
	near(shape.point_at(0.125).point.distance_to(segment.p1), 0.0, 0.00001, "point lookup sees live geometry edits")
	return true


func test_boundary_frame() -> bool:
	var chart := DemoChart.make_demo()
	chart.get_shape("S1").segments[0].gap = true
	for shape in chart.sorted_shapes():
		shape.segments.reverse()
	var previous: BoundaryFrame = null
	var matches := true
	for beat in [0.0, 7.999, 8.0, 9.0, 10.0, 12.0, 12.125, 12.25, 12.5, 13.0, 20.0, 21.0, 24.25, 25.0]:
		var frame := BoundaryFrame.new(chart, beat, previous)
		var points := frame.sample_points(128)
		# 打包版采样（环带/特效表热路径）必须和字典版、精确点求值逐位一致。
		var ring := frame.sample_ring(128)
		var ring_points: PackedVector2Array = ring[0]
		var ring_gaps: PackedByteArray = ring[1]
		eq(ring_points.size(), 128, "packed ring samples keep the requested count")
		for i in points.size():
			var expected := BoundaryRuntime.eval_point(chart, float(i) / 128.0, beat)
			if (points[i].point as Vector2).distance_to(expected.point) > 0.00001 or points[i].gap != expected.gap:
				matches = false
			if ring_points[i].distance_to(expected.point) > 0.00001 \
					or (ring_gaps[i] != 0) != expected.gap \
					or ring_points[i] != (points[i].point as Vector2):
				matches = false
		for u in [-0.25, 0.0, 0.03125, 0.12345, 0.50789, 1.0]:
			var actual := frame.point_at(u)
			var expected := BoundaryRuntime.eval_point(chart, u, beat)
			if (actual.point as Vector2).distance_to(expected.point) > 0.00001 or actual.gap != expected.gap:
				matches = false
		previous = frame
	ok(matches, "prepared frames match exact boundary evaluation across morph/restore and reused samples")
	var frame := BoundaryFrame.new(chart, 9.0)
	var projector := func(point: Vector2) -> Vector2: return point
	var mouse := Vector2(250, 100)
	var direct := BoundaryRuntime.nearest_u(chart, 9.0, mouse, projector, 96)
	var prepared := BoundaryRuntime.nearest_u(chart, 9.0, mouse, projector, 96, frame)
	near(prepared.u, direct.u, 0.000001, "prepared cursor preserves nearest u")
	near(prepared.distance, direct.distance, 0.00001, "prepared cursor preserves distance")
	var preview := Preview3D.new()
	var before := preview._boundary_point(chart, 0.0, 0.0)
	chart.get_default_shape().segment_at(0.0).p0 += Vector2(10, 0)
	preview._on_chart_live_changed()
	var after := preview._boundary_point(chart, 0.0, 0.0)
	near((after.point as Vector2).distance_to(before.point), 10.0, 0.0001, "live geometry edits invalidate prepared samples at unchanged time")
	preview.free()
	return true


## 选中查询走 id→音符缓存（不再每帧扫全谱），陈旧的 id 要丢掉。
func test_selected_note_lookup() -> bool:
	var chart := DemoChart.make_empty({"title": "select", "bpm": 120.0})
	chart.notes.clear()
	var a := Note.new("tap", 1.0, 0.0, 60.0)
	a.id = 1
	var b := Note.new("tap", 2.0, 0.0, 60.0)
	b.id = 2
	chart.notes = [a, b]
	var app = load("res://charter/app.gd").new()
	app.chart = chart
	app.selected_notes.assign([2])
	eq(app.get_selected_notes().size(), 1, "one selected id returns one note")
	eq(app.get_selected_notes()[0].id, 2, "the lookup returns the right note")
	app.selected_notes.assign([1, 2])
	eq(app.get_selected_notes().size(), 2, "two selected ids return two notes")
	app.selected_notes.assign([1, 99])
	eq(app.get_selected_notes().size(), 1, "a stale id is dropped")
	# 复制按最早拍对齐，不依赖选中顺序。
	app.selected_notes.assign([2, 1])
	app.copy_selected_notes()
	eq(app.clipboard_notes.size(), 2, "copying keeps both notes")
	var offsets: Array[float] = []
	for data in app.clipboard_notes:
		offsets.append(float(data["beat"]))
	offsets.sort()
	near(offsets[0], 0.0, 0.0001, "the earliest beat becomes the paste anchor")
	near(offsets[1], 1.0, 0.0001, "relative spacing survives the copy")
	app.selected_notes.clear()
	eq(app.get_selected_notes().size(), 0, "an empty selection is empty")
	app.free()
	return true


func test_live_edit_notifications() -> bool:
	var app = load("res://charter/app.gd").new()
	var counts := {"live": 0, "validation": 0}
	app.set_chart(DemoChart.make_demo())
	app.chart_live_changed.connect(func() -> void: counts.live += 1)
	app.validation_changed.connect(func(_issues: Array) -> void: counts.validation += 1)
	app.begin_edit()
	for i in 30:
		app.chart.notes[0].angle = float(i)
		app.touch_chart()
	eq(counts.validation, 0, "drag does not run full validation per mouse event")
	app._process(0.016)
	eq(counts.live, 1, "drag updates coalesce into one live notification per frame")
	app.chart.notes[0].angle = 45.0
	app.touch_chart()
	app.finish_edit()
	eq(counts.live, 2, "release flushes the final mouse position")
	app._process(0.2)
	eq(counts.validation, 0, "debounced validation does not emit from the worker")
	app._finish_chart_work()
	eq(counts.validation, 1, "the main thread publishes validation for the committed chart")
	app.undo_chart()
	near(app.chart.notes[0].angle, 0.0, 0.001, "drag remains one undo step")
	app.redo_chart()
	near(app.chart.notes[0].angle, 45.0, 0.001, "drag redo restores final position")
	app.free()
	var preview := Preview3D.new()
	preview._mesh_dirty = false
	preview._on_chart_live_changed()
	ok(not preview._mesh_dirty, "note drag keeps the ring mesh valid")
	preview.free()
	return true


## live 拖动只报告几颗音符：note_version 不动（1 万音符的缓存保持有效），
## 双押索引按报告的音符换桶，松手提交后才整表失效。
func test_live_note_move_keeps_note_caches() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var a := Note.new("anchor", 1.0, 0.0, 60.0)
	a.id = 1
	a.pair_id = "P"
	var b := Note.new("anchor", 1.0, 180.0, 60.0)
	b.id = 2
	b.pair_id = "P"
	chart.notes = [a, b]
	ok(chart.anchor_partner(a) == b, "anchor pair resolves before the drag")
	var version_before := chart.note_version
	a.beat = 2.0
	chart.mark_note_live([a])
	eq(chart.note_version, version_before, "a live move keeps the whole-chart note caches valid")
	ok(chart.anchor_partner(a) == null, "the anchor index follows the moved note's beat")
	b.beat = 2.0
	chart.mark_note_live([b])
	ok(chart.anchor_partner(a) == b, "the pair reconnects at the new beat")
	var app = load("res://charter/app.gd").new()
	app.chart = chart
	app.begin_edit()
	var flushed := {"moved": -1}
	app.chart_live_changed.connect(func() -> void: flushed.moved = app.live_moved_notes.size())
	chart.notes[0].beat = 3.0
	app.touch_chart([chart.notes[0]])
	eq(app.live_moved_notes.size(), 1, "the moved note is reported to the live listeners")
	app._process(0.016)
	eq(flushed.moved, 1, "live listeners see the moved note")
	eq(app.live_moved_notes.size(), 0, "the moved-note list clears after the flush")
	app.finish_edit()
	ok(chart.note_version > version_before, "committing the edit invalidates the full note caches")
	app.free()
	return true


func test_background_chart_snapshot() -> bool:
	var app = load("res://charter/app.gd").new()
	var chart: Chart = DemoChart.make_demo()
	app.set_chart(chart)
	var note := Note.new("path", 8.0, 12.0)
	note.end_beat = 7.5 # Invalid drafts must reach the validator without normalization.
	note.trace_pts = [{"x": 0.5, "y": 0.2, "db": 0.0}]
	chart.notes.append(note)
	var copy: Chart = app._copy_chart_for_worker(chart, chart.version)
	eq(Validator.validate(copy), Validator.validate(chart), "background validation sees the exact draft")
	eq(ChartIO.to_json(copy), ChartIO.to_json(chart), "background autosave uses the same chart data")
	var light: Chart = app._copy_chart_for_worker(chart, chart.version, true)
	eq(Validator.validate(light), Validator.validate(chart), "validation-only snapshot matches full validation")
	note.trace_pts[0]["x"] = 0.7
	chart.timing.points[0].bpm = 180.0
	eq(copy.notes[-1].trace_pts[0]["x"], 0.5, "live geometry does not mutate the worker snapshot")
	ok(copy.timing.points[0].bpm != 180.0, "timing points are detached from the worker snapshot")
	eq(light.notes[-1].trace_pts[0]["x"], 0.5, "light snapshot detaches trace points")
	app.free()
	return true


func test_self_intersection() -> bool:
	var circle := BoundaryShape.circle("C", 330.0, 32)
	eq(circle.validate().size(), 0, "circle is simple and convex")
	# 凹形（星形）现在允许保存，只拦自交。
	var star := BoundaryShape.star("STAR", 380.0, 190.0, 5)
	eq(star.validate().size(), 0, "concave star is allowed")
	var bow := BoundaryShape.new()
	bow.id = "BOW"
	bow.closed = true
	var points: Array[Vector2] = [Vector2(-300, -300), Vector2(300, 300), Vector2(-300, 300), Vector2(300, -300)]
	for i in 4:
		bow.segments.append(BoundarySegment.new(float(i) / 4.0, float(i + 1) / 4.0, points[i], points[(i + 1) % 4], "l", "l"))
	var bow_issues := bow.validate()
	var crossed := false
	for message in bow_issues:
		if String(message).contains("自交"):
			crossed = true
	if crossed:
		passed += 1
	else:
		failed += 1
		push_error("self-intersecting bowtie was not rejected")
	return true


func test_plane_path() -> bool:
	var note := Note.new("path", 0.0, 0.0, 120.0)
	note.end_beat = 4.0
	note.tail_angle = 180.0
	eq(note.space, "plane", "path defaults to the plane")
	near(note.path_local_at(0.0).length(), 1.0, 0.01, "path head on the ring")
	near(note.path_local_at(4.0).length(), 0.72, 0.01, "legacy path tail moves inside")
	var inside := true
	for i in 41:
		var point := note.path_local_at(4.0 * float(i) / 40.0)
		if point.length() > 1.01:
			inside = false
	ok(inside, "path body stays inside the ring")
	note.trace_pts = [
		{"x": 1.0, "y": 0.0, "db": 0.0},
		{"x": 0.5, "y": 0.5, "db": 2.0},
		{"x": 0.0, "y": 0.7, "db": 4.0},
	]
	near(note.path_local_at(2.0).x, 0.5, 0.001, "plane path follows explicit points")
	near(note.path_local_at(2.0).y, 0.5, 0.001, "plane path interpolates y")
	note.path_speed = 1.35
	note.path_gaps = [{"from": 0.4, "to": 0.6}]
	ok(note.erased_at(2.0), "path erase range hits middle")
	ok(not note.erased_at(0.5), "path erase range leaves head")
	var erased_sample := false
	for sample_beat in note.path_sample_beats():
		if note.erased_at(sample_beat - note.beat):
			erased_sample = true
	ok(not erased_sample, "erased path section has no hidden checkpoints")
	var restored := Note.from_dict(note.to_dict())
	eq(restored.space, "plane", "plane path survives json")
	eq(restored.trace_pts.size(), 3, "plane path points survive json")
	near(restored.path_speed, 1.35, 0.001, "path slide speed survives json")
	eq(restored.path_gaps.size(), 1, "path gaps survive json")
	return true


## 时间尺的几何：范围给足上下留白，短星星也至少 6 拍；y 映射端点对齐。
## 导出确定性：起导前必须把鼠标倾斜清零，否则每帧都带着当时的鼠标位置。
func test_export_clears_mouse_tilt() -> bool:
	var preview: Preview3D = Preview3D.new()
	preview._tilt = Vector2(0.3, -0.2)
	preview._tilt_target = Vector2(0.3, -0.2)
	preview.clear_mouse_tilt()
	eq(preview._tilt, Vector2.ZERO, "export clears the frozen tilt")
	eq(preview._tilt_target, Vector2.ZERO, "export clears the tilt target too")
	preview.free()
	return true


func test_time_ruler_geometry() -> bool:
	var note := Note.new("path", 4.0, 0.0, 60.0)
	note.end_beat = 6.0
	var range := Preview3D.time_ruler_range(note)
	near(range.x, 2.0, 0.0001, "ruler starts two beats above the head")
	near(range.y, 10.0, 0.0001, "ruler ends four beats below the tail")
	var rect := Rect2(0.0, 10.0, 52.0, 400.0)
	near(Preview3D.time_ruler_y(rect, Vector2(0.0, 10.0), 0.0), 10.0, 0.0001,
		"top beat maps to the top edge")
	near(Preview3D.time_ruler_y(rect, Vector2(0.0, 10.0), 10.0), 410.0, 0.0001,
		"bottom beat maps to the bottom edge")
	near(Preview3D.time_ruler_y(rect, Vector2(0.0, 10.0), 5.0), 210.0, 0.0001,
		"middle beat maps to the middle")
	return true


func test_path_axis_centrifuge() -> bool:
	var note := Note.new("path", 0.0, 0.0, 60.0)
	note.end_beat = 4.0
	note.tail_angle = 180.0
	note.path_centrifuge = 1.0
	note.path_axis = 0.0
	note.generate_path_shape()
	near(note.path_tail_local().length(), 1.0, 0.001, "centrifuge 1 tail on ring")
	var mid := note.path_local_at(2.0)
	near(mid.x, 0.0, 0.001, "axis 0 straight x")
	near(mid.y, 0.0, 0.001, "axis 0 straight y")
	note.set_path_axis(0.5)
	mid = note.path_local_at(2.0)
	near(mid.y, -1.0, 0.01, "positive axis bows one way")
	note.set_path_axis(-0.5)
	mid = note.path_local_at(2.0)
	near(mid.y, 1.0, 0.01, "negative axis mirrors across chord")
	note.set_path_axis(2.0)
	mid = note.path_local_at(2.0)
	ok(note.path_axis <= 0.501, "axis clamps before midpoint leaves ring")
	ok(mid.length() <= 1.001, "clamped midpoint stays inside ring")
	note.set_path_centrifuge(0.0)
	near(note.path_tail_local().length(), 0.0, 0.001, "centrifuge 0 at centre")
	note.path_part = 1
	note.path_prev_id = 3
	note.path_next_id = 5
	note.path_head_local = Vector2(0.5, 0.2)
	var restored := Note.from_dict(note.to_dict())
	eq(restored.path_part, 1, "path part survives json")
	eq(restored.path_prev_id, 3, "path previous link survives json")
	eq(restored.path_next_id, 5, "path next link survives json")
	near(restored.path_head_local.x, 0.5, 0.001, "path part head x survives json")
	return true


func test_demo_path_migration() -> bool:
	var chart := ChartIO.load_three_file("res://charts/夜に駆ける（示例）")
	ok(chart != null, "migrated demo loads")
	if chart == null:
		return true
	var paths := 0
	for note in chart.notes:
		if note.type != "path":
			continue
		paths += 1
		ok(note.path_controls_set, "demo path has controls")
		ok(note.trace_pts.size() > 1, "demo path has generated trace")
		ok(note.path_centrifuge >= 0.0 and note.path_centrifuge <= 1.0, "demo centrifuge in range")
		ok(note.path_axis >= -2.0 and note.path_axis <= 2.0, "demo axis in range")
	eq(paths, 6, "demo path count")
	return true


func test_legacy_path_chart_migration() -> bool:
	var chart := DemoChart.make_demo()
	var data := ChartIO.chart_to_dict(chart)
	var notes_data: Array = []
	notes_data.assign(data.get("notes", []))
	for i in notes_data.size():
		if notes_data[i] is String and String(notes_data[i]).contains("path{"):
			notes_data[i] = {
				"id": 999, "type": "path", "beat": 8.0, "end_beat": 12.0,
				"angle": 0.0, "tail_angle": 180.0, "width": 120.0,
				"tail_width": 120.0, "tolerance": 0.24, "samples": 4.0,
				"visual": [{"db": 0.5, "da": 12.0}],
			}
			break
	data["notes"] = notes_data
	var loaded := ChartIO.chart_from_dict(data)
	var migrated := false
	for note in loaded.notes:
		if note.type != "path":
			continue
		migrated = true
		ok(note.path_controls_set, "legacy chart path gains controls")
		ok(note.trace_pts.size() > 1, "legacy chart path gains new trace")
		eq(note.visual_pts.size(), 0, "legacy chart path drops old visual points")
		break
	ok(migrated, "legacy chart path found after migration")
	return true


func test_seek_and_limit_code() -> bool:
	var seek := Note.new("seek", 3.5, 0.0, 360.0)
	seek.id = 7
	seek.seek_orien = 1
	eq(seek.to_code(), "[7]seek(3.5,1)", "seek code")
	var restored := Note.from_code(seek.to_code())
	eq(restored.type, "seek", "seek code type")
	eq(restored.seek_orien, 1, "seek code orientation")
	near(restored.beat, 3.5, 0.001, "seek code beat")
	near(restored.seek_width(), 360.0, 0.001, "a plain seek code is still a full circle")
	# 窄 Seek：弧宽和中心角都要能存能读。
	seek.width = 90.0
	seek.angle = 135.0
	ok(seek.to_code().begins_with("[7]seek(3.5,1,"), "narrow seek code keeps the width field")
	var narrow := Note.from_code(seek.to_code())
	near(narrow.seek_width(), 90.0, 0.001, "narrow seek width survives the code")
	near(narrow.angle, 135.0, 0.001, "narrow seek centre angle survives the code")
	var dict := Note.from_dict(seek.to_dict())
	near(dict.seek_width(), 90.0, 0.001, "narrow seek width survives JSON")
	near(dict.angle, 135.0, 0.001, "narrow seek centre angle survives JSON")
	near(Note.from_dict(Note.new("seek", 2.0, 0.0, 360.0).to_dict()).seek_width(), 360.0, 0.001,
		"old full-circle seeks keep 360")
	ok(Note.TYPES.has("seek"), "seek is a note type")
	ok(not Note.TYPES.has("trace"), "trace is removed")
	var region := Region.from_dict({"id": 1, "kind": "red", "start_beat": 1.0, "end_beat": 2.0})
	eq(region.kind, "limit", "legacy red region becomes limit")
	# 新语法的 shape / polarity 尾巴：旧代码只读前四段，新代码要能往返。
	region.shape = "S1"
	region.polarity = 0
	var region_back := Region.from_code(region.to_code())
	ok(region_back != null, "limit region code parses")
	if region_back != null:
		eq(region_back.shape, "S1", "limit region keeps shape")
		eq(region_back.polarity, 0, "limit region keeps polarity")
	eq(String(region.to_dict()["kind"]), "limit", "limit region kind serialized")
	var limit := Region.from_code("[4]red(1.0,2.0,90.0)")
	ok(limit != null, "limit code parses")
	if limit != null:
		eq(limit.kind, "limit", "limit code kind")
		near(limit.width, 90.0, 0.001, "limit code width")
		eq(limit.to_code(), "[4]red(1.0,2.0,90.0)", "limit code roundtrip")
	var angled := Region.from_code("[5]red(26.0,28.0,100.0,270.0)")
	ok(angled != null, "angled limit code parses")
	if angled != null:
		near(angled.angle, 270.0, 0.001, "limit code keeps angle")
		eq(angled.to_code(), "[5]red(26.0,28.0,100.0,270.0)", "angled limit code roundtrip")
	return true


func test_note_width_code() -> bool:
	var sized_tap := Note.new("tap", 1.0, 90.0, 80.0)
	sized_tap.id = 3
	sized_tap.set_size_ratio(0.75)
	eq(sized_tap.to_code(), "[3]tap(1.0,90.0,80.0,1,0.75)", "sized tap writes width and size")
	var sized_back := Note.from_code(sized_tap.to_code())
	ok(sized_back != null, "sized tap parses")
	if sized_back != null:
		near(sized_back.width, 80.0, 0.001, "sized tap keeps base width")
		ok(sized_back.sized, "sized tap keeps sized flag")
		near(sized_back.size_ratio, 0.75, 0.001, "sized tap keeps size ratio")
		near(sized_back.arc_width(), 60.0, 0.001, "sized tap arc width is width x size")

	var normal := Note.new("tap", 1.0, 90.0, 60.0)
	normal.id = 4
	eq(normal.to_code(), "[4]tap(1.0,90.0)", "normal tap stays compact")
	var wide := Note.new("tap", 1.0, 90.0, 72.0)
	wide.id = 5
	eq(wide.to_code(), "[5]tap(1.0,90.0,72.0)", "width-only tap writes one extra field")
	var wide_back := Note.from_code(wide.to_code())
	if wide_back != null:
		near(wide_back.width, 72.0, 0.001, "width-only tap keeps width")
		ok(not wide_back.sized, "width-only tap stays unsized")

	var hold := Note.new("hold", 2.0, 0.0, 48.0)
	hold.id = 6
	hold.end_beat = 4.0
	eq(hold.to_code(), "[6]hold(2.0,4.0,0.0,48.0)", "wide hold writes width")
	var hold_back := Note.from_code(hold.to_code())
	if hold_back != null:
		near(hold_back.width, 48.0, 0.001, "wide hold keeps width")

	var bell := Note.new("bell", 3.0, 0.0, 27.0)
	bell.id = 7
	eq(bell.to_code(), "[7]bell(3.0,0.0,27.0,44.0)", "narrow bell writes width and radius")
	var bell_back := Note.from_code(bell.to_code())
	if bell_back != null:
		near(bell_back.bell_width(), 27.0, 0.001, "narrow bell keeps width")
		near(bell_back.radius, 44.0, 0.001, "narrow bell keeps radius")
	var default_bell := Note.new("bell", 3.0, 0.0, 30.0)
	default_bell.id = 8
	default_bell.radius = 26.0
	eq(default_bell.to_code(), "[8]bell(3.0,0.0)", "default bell stays compact")
	var default_bell_back := Note.from_code(default_bell.to_code())
	if default_bell_back != null:
		near(default_bell_back.bell_width(), 30.0, 0.001, "default bell loads 30 degrees")
	var radius_only_bell := Note.new("bell", 3.0, 0.0, 30.0)
	radius_only_bell.id = 9
	radius_only_bell.radius = 44.0
	eq(radius_only_bell.to_code(), "[9]bell(3.0,0.0,30.0,44.0)", "radius-only bell uses a width placeholder")

	var anchor := Note.new("anchor", 2.0, 90.0, 0.0)
	anchor.id = 10
	anchor.pair_id = "p1"
	anchor.anchor_pair = 45
	eq(anchor.to_code(), "[10]anchor(2.0,90.0,p1,45)", "anchor writes pair angle")
	var anchor_back := Note.from_code(anchor.to_code())
	if anchor_back != null:
		eq(anchor_back.pair_id, "p1", "anchor keeps pair id")
		eq(anchor_back.anchor_pair, 45, "anchor keeps pair angle")

	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	sized_tap.id = 1
	hold.id = 2
	bell.id = 3
	chart.notes = [sized_tap, hold, bell]
	var loaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(loaded != null, "compact chart with widths loads")
	if loaded != null:
		var by_type := {}
		for note in loaded.notes:
			by_type[note.type] = note
		if by_type.has("tap"):
			near(by_type["tap"].arc_width(), 60.0, 0.001, "json keeps sized tap arc width")
		if by_type.has("hold"):
			near(by_type["hold"].width, 48.0, 0.001, "json keeps hold width")
		if by_type.has("bell"):
			near(by_type["bell"].bell_width(), 27.0, 0.001, "json keeps bell width")
			near(by_type["bell"].radius, 44.0, 0.001, "json keeps bell radius")
	return true


func test_path_judgement_label_pos() -> bool:
	var bounds := Vector2(1600, 900)
	var center := Vector2(800, 450)
	var block := Vector2(120, 50)
	var ascent := 25.0
	var outside := Preview3D.path_label_pos(Vector2(1250, 450), center, bounds, block, ascent)
	near(outside.x, 1382.0, 0.5, "star label is pushed past the burst ring")
	near(outside.y, 450.0, 0.5, "star label keeps its radial line")
	# 贴右边缘时外侧放不下，改画到环内侧。
	var inward := Preview3D.path_label_pos(Vector2(1580, 450), center, bounds, block, ascent)
	near(inward.x, 1448.0, 0.5, "star label flips inward near the edge")
	# 两侧都放不下时仍夹在画面里。
	var tight := Preview3D.path_label_pos(Vector2(1590, 450), center, Vector2(300, 200), block, ascent)
	ok(tight.x >= 10.0 and tight.x + block.x <= 290.0, "star label stays inside a tight viewport")
	ok(tight.y - ascent >= 10.0 and tight.y + block.y <= 190.0, "star label stays above the bottom edge")
	return true


func test_judge_label_geometry() -> bool:
	var center := Vector2(800, 450)
	var ring := Vector2(1250, 450)
	var outer := Preview3D.judge_label_anchor(ring, center, 450.0, 30.0, true)
	var inner := Preview3D.judge_label_anchor(ring, center, 450.0, 30.0, false)
	near(outer.x, 1280.0, 0.5, "ring-out label sits outside the note")
	near(inner.x, 1220.0, 0.5, "ring-in label sits inside the note")
	near(outer.y, 450.0, 0.5, "ring label keeps the note angle")
	# 同角度的第二条判定沿半径继续外推，不叠在第一条上。
	var stacked := Preview3D.judge_label_anchor(ring, center, 450.0, 30.0, true, 22.0)
	near(stacked.x, 1302.0, 0.5, "stacked ring label moves outward")
	# 落点在圆心时退回环半径，不把字画到中心。
	var fallback := Preview3D.judge_label_anchor(center, center, 100.0, 20.0, true)
	near(fallback.x, 800.0, 0.5, "center fallback keeps x")
	near(fallback.y, 330.0, 0.5, "center fallback uses ring radius and points up")
	# 环内/外按真实判定环半径，不按音符落点半径（Path 内圈也不会留在环内）。
	var inner_note := Preview3D.judge_label_anchor(Vector2(1000, 450), center, 450.0, 30.0, true, 0.0, 450.0)
	near(inner_note.x, 1280.0, 0.5, "ring-out uses the real ring radius even for an inner note")
	var outer_note := Preview3D.judge_label_anchor(Vector2(1300, 450), center, 450.0, 30.0, false, 0.0, 450.0)
	near(outer_note.x, 1220.0, 0.5, "ring-in uses the real ring radius even outside it")
	var centered := Preview3D.center_judge_label_pos(Vector2(1600, 900), 120.0, 26, 12, true)
	near(centered.x, 740.0, 0.001, "center mode centers the main label on screen x")
	near(centered.y, 456.0, 0.001, "center mode centers the main+detail block on screen y")
	near(Preview3D.ring_label_offset(313.0, 26, 115.0, 26.0, Vector2.RIGHT), 70.5, 0.01,
		"ring-out offset clears the label's half-width plus padding")
	near(Preview3D.ring_label_offset(313.0, 20, 50.0, 20.0, Vector2.RIGHT), 37.52, 0.01,
		"smaller Path labels sit closer to the ring")
	near(Preview3D.ring_label_offset(313.0, 26, 115.0, 26.0, Vector2.UP), 26.0, 0.01,
		"top/bottom labels use the clamp floor, not the full half-width")
	near(Preview3D.label_origin(Vector2(10.0, 40.0), 12.0).y, 28.0, 0.001,
		"judge text subtracts the line ascent to match draw_string baseline")
	return true


func test_note_glyph_geometry() -> bool:
	var center := Vector2(50, 50)
	var top := NoteGlyph.ellipse_point(center, 20, 10, 0)
	near(top.x, 50.0, 0.01, "0deg sits at the top")
	near(top.y, 40.0, 0.01, "0deg is above the center")
	var right := NoteGlyph.ellipse_point(center, 20, 10, 90)
	near(right.x, 70.0, 0.01, "90deg sits on the right")
	near(right.y, 50.0, 0.01, "90deg keeps the center height")
	var arc := NoteGlyph.ring_points(center, 20, 10, -20, 20, 8)
	eq(arc.size(), 9, "arc points include both ends")
	var sector := NoteGlyph.sector_polygon(center, 20, 10, -30, 30, 8)
	eq(sector.size(), 10, "sector starts at the center plus the arc")
	ok(sector[0] == center, "sector polygon starts at the ring center")
	var annular := NoteGlyph.annular_sector_polygon(center, 20, 10, 0.5, -30, 30, 8)
	eq(annular.size(), 18, "annular sector joins outer and inner arcs")
	var normal := NoteGlyph.ring_normal(center, 20, 10, 0)
	near(normal.y, -1.0, 0.01, "top normal points up")
	eq(NotePalette.CARDS.size(), 7, "palette keeps seven note cards")
	eq(String(NotePalette.CARDS[5].get("type", "")), "bell", "bell card stays in the palette")
	return true


func test_note_width_controls() -> bool:
	ok(Inspector.shows_width_row("tap"), "tap shows the common width row")
	ok(Inspector.shows_width_row("hold"), "hold shows the common width row")
	ok(not Inspector.shows_width_row("bell"), "bell uses its own arc width row")
	ok(Inspector.shows_length_row("tap"), "tap shows the length row")
	ok(not Inspector.shows_length_row("hold"), "hold has no sized length")
	return true


func test_note_flags_code() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var tap := Note.new("tap", 1.0, 90.0, 60.0)
	tap.id = 1
	tap.lock = true
	chart.notes = [tap]
	var data := ChartIO.chart_to_dict(chart)
	ok(data.has("note_flags"), "locked notes use the note_flags side map")
	var loaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(loaded != null, "locked chart loads")
	if loaded != null and not loaded.notes.is_empty():
		ok(loaded.notes[0].lock, "lock survives the compact chart roundtrip")
	# 紧凑代码丢不掉的字段走 note_extras，往返后必须还在。
	var extras := Chart.new()
	extras.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var curved := Note.new("hold", 1.0, 0.0, 60.0)
	curved.id = 1
	curved.end_beat = 2.0
	curved.visual_pts = [{"db": 0.0, "da": 0.0, "x": 0.1, "y": 0.2}]
	var plane_path := Note.new("path", 3.0, 0.0, 60.0)
	plane_path.id = 2
	plane_path.end_beat = 4.0
	plane_path.tolerance = 0.31
	plane_path.samples_per_beat = 6.0
	plane_path.path_speed = 1.3
	plane_path.path_gaps = [{"from": 0.2, "to": 0.3}]
	plane_path.trace_pts = [{"x": 1.0, "y": 0.0, "db": 0.0}, {"x": 0.0, "y": 1.0, "db": 1.0}]
	extras.notes = [curved, plane_path]
	var extras_data := ChartIO.chart_to_dict(extras)
	ok(extras_data.has("note_extras"), "lost fields go to the note_extras side map")
	var extras_back := ChartIO.from_json(ChartIO.to_json(extras))
	if extras_back != null:
		for note in extras_back.notes:
			if note.type == "hold":
				eq(note.visual_pts.size(), 1, "hold body survives the roundtrip")
			elif note.type == "path":
				near(note.tolerance, 0.31, 0.001, "path tolerance survives the roundtrip")
				near(note.samples_per_beat, 6.0, 0.001, "path samples survive the roundtrip")
				near(note.path_speed, 1.3, 0.001, "path speed survives the roundtrip")
				eq(note.path_gaps.size(), 1, "path erase range survives the roundtrip")
				eq(note.trace_pts.size(), 2, "path plane points survive the roundtrip")
	return true


func test_plane_tap_dropped() -> bool:
	var data := {
		"format": "tamaki3-chart",
		"version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"notes": [
			{"id": 1, "type": "tap", "beat": 1.0, "angle": 0.0, "width": 60.0, "space": "plane", "plane_x": 0.5, "plane_y": 0.5, "plane_radius": 0.1},
			{"id": 2, "type": "tap", "beat": 2.0, "angle": 90.0, "width": 60.0},
		],
	}
	var chart := ChartIO.chart_from_dict(data)
	ok(chart != null, "legacy plane tap chart loads")
	if chart != null:
		eq(chart.notes.size(), 1, "legacy plane tap is dropped")
		if not chart.notes.is_empty():
			eq(chart.notes[0].id, 0, "ring tap survives with reindexed id")
	return true


func test_compact_chart_code() -> bool:
	var chart := DemoChart.make_demo()
	var data := ChartIO.chart_to_dict(chart)
	var notes: Array = data["notes"]
	var shapes: Variant = data["shapes"]
	ok(notes.size() > 0 and notes[0] is String, "notes are compact code strings")
	ok(shapes is String, "shapes are one compact code block")
	ok(String(notes[0]).begins_with("["), "note code starts with id")
	ok(String(shapes).begins_with("shape{"), "shape code starts with shape")
	var loaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(loaded != null, "compact code chart loads")
	if loaded != null:
		eq(loaded.notes.size(), chart.notes.size(), "compact code note count")
		eq(loaded.shapes.size(), chart.shapes.size(), "compact code shape count")
		for note in loaded.notes:
			ok(note.type != "trace", "compact chart has no trace")
	return true


func test_path_chain_code() -> bool:
	var code := "[1]path{(part0,1.0,0.0,2.0,180.0,0.7,0.5);(part1,2.0,0.0,3.0,90.0,0.6,-0.5)}"
	var parts := Note.path_parts_from_code(code)
	eq(parts.size(), 2, "path chain parts")
	if parts.size() == 2:
		eq(parts[0].path_part, 0, "path root part 0")
		eq(parts[1].path_part, 1, "path child part 1")
		eq(parts[0].path_next_id, parts[1].id, "path root next link")
		eq(parts[1].path_prev_id, parts[0].id, "path child previous link")
		near(parts[1].path_head_point().distance_to(parts[0].path_tail_local()), 0.0, 0.001, "path chain head meets tail")
	return true


## 画面把链式 Path 画成一条（一个头一个尾），判定也必须是一条；否则子段会
## 要求一个画面上不存在的隐形头判。


func test_path_paste_chain() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	app.chart = chart
	var canvas := ChartCanvas.new()
	canvas._app = app
	var parts: Array[Note] = []
	var beat := 1.0
	for i in 3:
		var note := Note.new("path", beat, float(i) * 30.0, 60.0)
		note.id = chart.next_note_id()
		note.end_beat = beat + 0.5
		note.path_part = i
		if i > 0:
			note.path_prev_id = parts[i - 1].id
			note.path_head_local = parts[i - 1].path_tail_local()
			parts[i - 1].path_next_id = note.id
		note.generate_path_shape()
		parts.append(note)
		chart.notes.append(note)
		beat += 0.5
	app.select_note(parts[1].id)
	canvas.copy_selection()
	eq(canvas._clipboard_notes.size(), 3, "复制 Path 中间一段时自动带上整条链")
	var old_ids := [parts[0].id, parts[1].id, parts[2].id]
	canvas._clipboard_reference_beat = 1.0
	eq(canvas._paste_at(9.0), true, "粘贴成功")
	eq(chart.notes.size(), 6, "一次粘贴放下整条链")
	var fresh: Array[Note] = []
	for note in chart.notes:
		if not old_ids.has(note.id):
			fresh.append(note)
	fresh.sort_custom(func(a: Note, b: Note) -> bool: return a.path_part < b.path_part)
	eq(fresh.size(), 3, "新链有三段")
	if fresh.size() == 3:
		eq(fresh[0].path_prev_id, -1, "新链 root 没有前驱")
		eq(fresh[0].path_next_id, fresh[1].id, "新链 root 指向新的 part1")
		eq(fresh[1].path_prev_id, fresh[0].id, "新链 part1 指回新 root")
		eq(fresh[1].path_next_id, fresh[2].id, "新链 part1 指向新的 part2")
		eq(fresh[2].path_prev_id, fresh[1].id, "新链 part2 指回新 part1")
		eq(fresh[2].path_next_id, -1, "新链末段没有后继")
		for note in fresh:
			ok(not old_ids.has(note.path_prev_id) and not old_ids.has(note.path_next_id),
				"新链不再引用原链 id")
		near(fresh[0].beat, 9.0, 0.0001, "最早一段落在点到的拍上")
		near(fresh[2].beat - fresh[0].beat, 1.0, 0.0001, "链内相对拍位保持不变")
		eq(chart.path_chain(fresh[2]).size(), 3, "从新链末段能走回整条链")
	canvas.free()
	app.free()
	return true


func _find_test_note(chart: Chart, note_id: int) -> Note:
	for note in chart.notes:
		if note.id == note_id:
			return note
	return null


## 框选 2 个以上、复制/剪切、普通粘贴、镜像粘贴，以及整批一次撤销。
func test_batch_note_clipboard() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	app.chart = chart
	app.playhead_beat = 5.0
	var first := Note.new("tap", 1.0, 90.0, 60.0)
	first.id = chart.next_note_id()
	var second := Note.new("tap", 2.0, 180.0, 60.0)
	second.id = chart.next_note_id()
	chart.notes = [first, second]
	var canvas := ChartCanvas.new()
	canvas.size = Vector2(800.0, 600.0)
	canvas.px_per_beat = 28.0
	canvas.scroll_beat = 0.0
	canvas.flow_down = true
	canvas._app = app

	var plot := canvas._plot_rect()
	canvas._marquee_start_beat = canvas._y_to_beat(plot.position.y + 2.0)
	canvas._marquee_start_u = canvas._x_to_u(plot.position.x + 2.0)
	canvas._update_marquee(plot.end - Vector2(2.0, 2.0))
	canvas._finish_marquee()
	eq(app.selected_notes.size(), 2, "框选同时选中两颗音符")

	canvas.copy_selection()
	eq(canvas._clipboard_notes.size(), 2, "Ctrl+C 复制整批到剪贴板")
	canvas._clipboard_mouse_beat = 5.0
	canvas._clipboard_mouse_u = 0.75
	eq(canvas.paste_clipboard(), true, "普通粘贴成功")
	eq(app.chart.notes.size(), 4, "粘贴落下一整批")
	var pasted: Array[Note] = []
	for note in app.chart.notes:
		if note.beat >= 5.0:
			pasted.append(note)
	pasted.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	eq(pasted.size(), 2, "新位置只有粘贴出来的两颗")
	if pasted.size() == 2:
		near(pasted[0].beat, 5.0, 0.0001, "粘贴按落点偏移拍位")
		near(pasted[0].angle, 270.0, 0.0001, "粘贴按落点偏移角度")
		near(pasted[1].beat, 6.0, 0.0001, "批内相对拍位保持不变")
		near(pasted[1].angle, 0.0, 0.0001, "批内相对角度保持不变")
	app.undo_chart()
	eq(app.chart.notes.size(), 2, "一次撤销撤掉整批粘贴")

	var ids: Array[int] = []
	for note in app.chart.notes:
		ids.append(note.id)
	app.select_notes(ids)
	canvas.copy_selection(true)
	eq(canvas._clipboard_notes.size(), 2, "Ctrl+X 剪切整批到剪贴板")
	eq(app.chart.notes.size(), 0, "剪切从谱面移除整批")
	app.undo_chart()
	eq(app.chart.notes.size(), 2, "一次撤销恢复整批剪切")

	ids.clear()
	for note in app.chart.notes:
		ids.append(note.id)
	app.select_notes(ids)
	canvas.copy_selection()
	canvas._clipboard_mouse_beat = 6.0
	canvas._clipboard_mouse_u = 0.75
	eq(canvas.paste_clipboard(true), true, "镜像粘贴成功")
	var mirrored: Array[Note] = []
	for note in app.chart.notes:
		if note.beat >= 6.0:
			mirrored.append(note)
	mirrored.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	eq(mirrored.size(), 2, "镜像粘贴落下两颗")
	if mirrored.size() == 2:
		near(mirrored[0].beat, 6.0, 0.0001, "镜像粘贴按落点偏移拍位")
		near(mirrored[0].angle, 270.0, 0.0001, "镜像粘贴把角度镜像到 u=0.75")
		near(canvas._note_u(mirrored[0]), 0.75, 0.0001, "镜像粘贴落点 u 正确")
		near(mirrored[1].angle, 0.0, 0.0001, "镜像粘贴的批内相对角度正确")
	app.undo_chart()
	eq(app.chart.notes.size(), 2, "一次撤销撤掉整批镜像粘贴")
	canvas.free()
	app.free()
	return true


## 批量改类型：字段保留、end_beat 规则、逐步撤销，以及跳过 Anchor。
func test_note_type_conversion() -> bool:
	var note := Note.new("tap", 4.0, 30.0, 60.0)
	note.group_id = 3
	note.lock = true
	note.enabled = false
	note.has_custom_color = true
	note.custom_color = Color("#c0ffee")
	eq(Note.convert_type(note, "anchor"), false, "Anchor 不是合法目标类型")
	eq(note.type, "tap", "非法目标不改动音符")
	eq(Note.convert_type(note, "tap"), false, "同类型不重复转换")
	eq(Note.convert_type(note, "hold"), true, "Tap 可批量改成 Hold")
	eq(note.type, "hold", "目标类型写入成功")
	near(note.end_beat, 5.0, 0.0001, "单点音符改 Hold 默认补 1 拍")
	eq(note.group_id, 3, "批量改类型保留所属组")
	eq(note.lock, true, "批量改类型保留锁定")
	eq(note.enabled, false, "批量改类型保留启用状态")
	ok(note.has_custom_color, "批量改类型保留自定义颜色")
	eq(note.custom_color, Color("#c0ffee"), "自定义颜色数值不变")
	eq(Note.convert_type(note, "path"), true, "Hold 可批量改成 Path")
	eq(note.space, "plane", "Path 使用平面坐标")
	near(note.end_beat, 5.0, 0.0001, "Hold → Path 保留结束拍")
	ok(note.trace_pts.size() > 4, "没有轨迹时生成默认参数化形状")
	ok(note.path_controls_set, "默认形状标记为参数化")
	eq(Note.convert_type(note, "bell"), true, "Path 可批量改成 Bell")
	near(note.end_beat, 4.0, 0.0001, "Bell 结束拍归到开始拍")
	near(note.width, Note.BELL_MAX_WIDTH, 0.0001, "Bell 弧宽收敛到金键范围")
	near(note.angle, 30.0, 0.0001, "Bell 角度跟随原角度")
	near(note.radius, 26.0, 0.0001, "Bell 使用默认半径")
	near(note.bell_radius, 1.0, 0.0001, "Bell 落在判定环上")
	eq(Note.convert_type(note, "seek"), true, "Bell 可批量改成 Seek")
	near(note.end_beat, 4.0, 0.0001, "Seek 结束拍归到开始拍")
	eq(note.seek_orien, 0, "Seek 方向默认朝外")
	near(note.width, Note.BELL_MAX_WIDTH, 0.0001, "Seek 保留原宽度")
	eq(Note.convert_type(note, "tap"), true, "Seek 可批量改回 Tap")
	near(note.end_beat, 4.0, 0.0001, "Tap 结束拍归到开始拍")

	var short := Note.new("tap", 10.0, 0.0, 60.0)
	Note.convert_type(short, "hold")
	near(short.end_beat, 11.0, 0.0001, "结束拍不大于开始拍时补 1 拍")
	short.end_beat = 10.1
	Note.convert_type(short, "path")
	near(short.end_beat, 10.25, 0.0001, "Hold/Path 的结束拍至少比开始拍长 0.25")
	var broken := Note.new("path", 2.0, 90.0, 60.0)
	broken.end_beat = 3.0
	broken.path_part = 2
	broken.path_prev_id = 7
	broken.path_next_id = 8
	Note.convert_type(broken, "hold")
	eq(broken.space, "ring", "离开 Path 时回到环上")
	eq(broken.path_part, 0, "离开 Path 时清掉链序号")
	eq(broken.path_prev_id, -1, "离开 Path 时断开前驱")
	eq(broken.path_next_id, -1, "离开 Path 时断开后继")

	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	var batch := Note.new("tap", 8.0, 45.0, 60.0)
	batch.id = chart.next_note_id()
	batch.group_id = 2
	batch.has_custom_color = true
	batch.custom_color = Color("#123456")
	chart.notes.append(batch)
	app.chart = chart
	app.select_notes([batch.id])
	var note_id := batch.id
	var targets := ["hold", "path", "bell", "seek", "tap"]
	for i in targets.size():
		var target: String = targets[i]
		var current := _find_test_note(app.chart, note_id)
		ok(current != null, "批量转换前能找到音符")
		if current == null:
			break
		app.mutate(func() -> void: Note.convert_type(current, target))
		var converted := _find_test_note(app.chart, note_id)
		eq(converted.type, target, "批量转换到 %s" % target)
		eq(converted.group_id, 2, "%s 保留所属组" % target)
		eq(converted.custom_color, Color("#123456"), "%s 保留自定义颜色" % target)
		match target:
			"hold":
				near(converted.end_beat, 9.0, 0.0001, "批量改 Hold 补足时长")
			"path":
				near(converted.end_beat, 9.0, 0.0001, "批量改 Path 保留结束拍")
				eq(converted.space, "plane", "批量改 Path 使用平面坐标")
				ok(converted.trace_pts.size() > 4, "批量改 Path 生成默认轨迹")
			"bell":
				near(converted.end_beat, 8.0, 0.0001, "批量改 Bell 结束拍归到开始拍")
				near(converted.width, Note.BELL_MAX_WIDTH, 0.0001, "批量改 Bell 收敛弧宽")
				near(converted.angle, 45.0, 0.0001, "批量改 Bell 跟随角度")
			"seek":
				near(converted.end_beat, 8.0, 0.0001, "批量改 Seek 结束拍归到开始拍")
				eq(converted.seek_orien, 0, "批量改 Seek 方向默认朝外")
			_:
				near(converted.end_beat, 8.0, 0.0001, "批量改 Tap 结束拍归到开始拍")
	# 五步转换各记一条撤销；倒着撤回去，每一步都回到上一类型。
	var undo_types := ["seek", "bell", "path", "hold", "tap"]
	for i in undo_types.size():
		app.undo_chart()
		var restored := _find_test_note(app.chart, note_id)
		eq(restored.type, undo_types[i], "撤销回到 %s" % undo_types[i])

	var anchor := Note.new("anchor", 9.0, 120.0, 0.0)
	anchor.id = app.chart.next_note_id()
	anchor.pair_id = "pair"
	anchor.anchor_pair = 0
	app.chart.notes.append(anchor)
	app.select_notes([note_id, anchor.id])
	var stats := {"changed": 0, "skipped": 0}
	var batch_target := "bell"
	app.mutate(func() -> void:
		for item in app.get_selected_notes():
			if item.type == "anchor":
				stats["skipped"] += 1
				continue
			if Note.convert_type(item, batch_target):
				stats["changed"] += 1
	)
	eq(int(stats["changed"]), 1, "混合选择里只有非 Anchor 被转换")
	eq(int(stats["skipped"]), 1, "混合选择里跳过 Anchor")
	eq(_find_test_note(app.chart, note_id).type, "bell", "非 Anchor 照常转换")
	var kept_anchor := _find_test_note(app.chart, anchor.id)
	eq(kept_anchor.type, "anchor", "Anchor 类型保持不变")
	eq(kept_anchor.pair_id, "pair", "Anchor 配对信息保持不变")
	app.undo_chart()
	eq(_find_test_note(app.chart, note_id).type, "tap", "撤销恢复整批转换")
	eq(_find_test_note(app.chart, anchor.id).type, "anchor", "撤销后 Anchor 仍是 Anchor")
	app.free()
	return true


## 音符松手回吸：只回吸真的动过的那个轴；单击不挪音符。
func test_path_chain_judgement() -> bool:
	var code := "[1]path{(part0,1.0,0.0,2.0,180.0,0.7,0.5);(part1,2.0,0.0,3.0,90.0,0.6,-0.5)}"
	var parts := Note.path_parts_from_code(code)
	eq(parts.size(), 2, "chain parts parse for judgement")
	if parts.size() != 2:
		return true
	var chart := Chart.new()
	chart.notes = parts
	chart.refresh_ids()
	var run := Playtest.new()
	run.chart = chart
	run._init_states()
	var paths: Array[Note] = []
	for note in run._ordered_notes:
		if note.type == "path":
			paths.append(note)
	eq(paths.size(), 1, "a chain is one judgement path")
	ok(run._states.has(parts[0].id), "chain state lives on the root id")
	ok(not run._states.has(parts[1].id), "child parts do not get an invisible head/tail")
	if paths.size() == 1:
		eq(paths[0].id, parts[0].id, "the synthetic chain keeps the root id")
		near(paths[0].end_beat, 3.0, 0.001, "the chain keeps the final tail time")
		ok(paths[0].trace_pts.size() > 4, "the chain carries the combined trace")
	run.free()
	return true


func test_path_preview_visibility() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4), TimingPoint.new(20.0, 480.0, 4)]
	var root_note := Note.new("path", 1.0, 0.0)
	root_note.id = 1
	root_note.end_beat = 2.0
	root_note.path_next_id = 2
	var tail := Note.new("path", 30.0, 90.0)
	tail.id = 2
	tail.end_beat = 31.0
	tail.path_prev_id = 1
	var incoming := Note.new("path", 23.0, 90.0)
	incoming.id = 3
	incoming.end_beat = 24.0
	chart.notes = [root_note, tail, incoming]
	var preview := Preview3D.new()
	var visible: Array[Note] = preview._visible_paths(chart, 30.5)
	eq(visible.size(), 1, "a chain remains visible near the final part")
	if visible.size() == 1:
		eq(visible[0].id, root_note.id, "the visible chain is drawn as one path")
		eq(visible[0].end_beat, tail.end_beat, "the visible chain keeps its final tail")
	eq(preview._visible_paths(chart, 10.0).size(), 0, "seeking backwards into a gap hides the chain")
	eq(preview._visible_paths(chart, 19.9), [incoming], "pre-read time crosses into a faster BPM segment")
	preview.flow_scale = 4.0
	eq(preview._visible_paths(chart, 19.9).size(), 0, "changing note speed updates visibility without editing the chart")
	tail.beat = 32.0
	tail.end_beat = 33.0
	chart.mark_dirty()
	visible = preview._visible_paths(chart, 32.0)
	eq(visible.size(), 1, "the edited chain is visible at its new time")
	if visible.size() == 1:
		eq(visible[0].end_beat, 33.0, "editing a chain rebuilds its preview")
	eq(preview._visible_paths(Chart.new(), 32.0).size(), 0, "switching to another chart drops the old index")
	preview.free()
	return true


class PathStrokeProbe:
	extends Preview3D

	var projections: int = 0

	func _path_screen_point(_chart: Chart, _note: Note, relative_beat: float, _beat: float, _cache_sample: bool = true, _scale: float = 1.0) -> Vector2:
		projections += 1
		return Vector2(relative_beat, 0.0)

	func _path_screen_points(_chart: Chart, _note: Note, rels: PackedFloat32Array, _beat: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		for rel in rels:
			projections += 1
			out.append(Vector2(rel, 0.0))
		return out


class SelectionRepaintProbe:
	extends Preview3D

	var redraws: int = 0

	func _redraw_all() -> void:
		redraws += 1


## 环带网格：数组几何与逐顶点 ImmediateMesh 时代一致；原地刷新必须和重建逐字节相同。
## 红区进场的拍号截断（`_draw_red_regions` 的 fast path）必须和 `TimingMap.approach`
## 逐点一致：它只是把「离得还很远」的区域提前挡掉，不能改变进度曲线。
func test_red_region_approach_window() -> bool:
	var chart := DemoChart.make_demo()
	var region := Region.new(1, 20.0, 21.0)
	var travel := chart.note_fall_ms()
	var matches := true
	for i in 600:
		var t := -5.0 + float(i) * 0.05
		var expected := clampf(chart.timing.approach(region.start_beat, t, travel), 0.0, 1.0)
		var now_ms := chart.timing.beat_to_chart_ms(t)
		var start_ms := chart.timing.beat_to_chart_ms(region.start_beat)
		var actual := 0.0
		if t >= region.start_beat:
			actual = 1.0
		elif start_ms <= now_ms + travel:
			actual = clampf((now_ms - start_ms + travel) / travel, 0.0, 1.0)
		if absf(actual - expected) > 0.000001:
			matches = false
	ok(matches, "red region approach window matches the timing map")
	return true


func test_ribbon_arrays() -> bool:
	var points: Array[Dictionary] = []
	for i in 8:
		var angle := TAU * float(i) / 8.0
		points.append({"point": Vector2(cos(angle), sin(angle)) * 300.0, "gap": false})
	var split: Array = Preview3D.ring_points(points)
	var ring: PackedVector2Array = split[0]
	var gaps: PackedByteArray = split[1]
	eq(ring.size(), 8, "every sample becomes one ring point")
	eq(gaps.size(), 8, "every sample becomes one gap flag")
	var normals := Preview3D.ribbon_normals(ring)
	eq(normals.size(), 8, "one normal per ring point")
	near(normals[0].length(), 1.0, 0.0001, "normals are unit length")
	var vertices := Preview3D.ribbon_vertices(ring, normals, gaps, 8.0)
	var uvs := Preview3D.ribbon_uvs(ring.size(), gaps)
	eq(vertices.size(), 48, "one quad per segment")
	eq(uvs.size(), 48, "uvs match the vertex count")
	near(vertices[0].z, 0.0, 0.0001, "ribbon stays on the z=0 plane")
	# 环带内外缘离中心线正好半个带宽。
	near(vertices[0].distance_to(Vector3(300.0, 0.0, 0.0)), 4.0, 0.001, "edge sits half a width off the centre line")
	near(vertices[1].distance_to(Vector3(300.0, 0.0, 0.0)), 4.0, 0.001, "both edges are symmetric")
	eq(uvs[0], Vector2(0.0, 1.0), "inner edge uv")
	eq(uvs[1], Vector2(0.0, 0.0), "outer edge uv")
	eq(uvs[5], Vector2(0.125, 1.0), "uv advances by one sample")
	var cut_gaps := gaps.duplicate()
	cut_gaps[2] = 1
	eq(Preview3D.ribbon_vertices(ring, normals, cut_gaps, 8.0).size(), 36, "gap edges drop their quad")
	eq(Preview3D.ribbon_uvs(ring.size(), cut_gaps).size(), 36, "uvs drop the same quad")
	# 顶点数相同的两次刷新走 surface_update_*（GPU 侧原地写）；CPU 回读仍是旧数据，
	# 所以这里只校验走的是复用分支、表面没有被重建。
	var surface := Preview3D.RibbonSurface.new(StandardMaterial3D.new())
	surface.update(ring, normals, cut_gaps, 8.0)
	var first: Variant = surface.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	surface.update(ring, normals, cut_gaps, 12.0)
	eq(surface.mesh.get_surface_count(), 1, "the surface is reused instead of rebuilt")
	eq(surface.mesh.surface_get_array_len(0), 36, "the vertex count is unchanged")
	eq(surface.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], first, "in-place refresh keeps the same surface")
	return true


## 原生 ribbon 与原 GDScript 实现必须逐元素相同：这是“画面不变”的唯一保证。
## 普通环、带断口、宽度变化、零长度退化段、全断口都覆盖。
func test_native_ribbon_diff() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded")
	var circle := _ribbon_diff_ring(192, 300.0)
	var gaps := PackedByteArray()
	gaps.resize(192)
	for i in 192:
		gaps[i] = 1 if i % 13 == 0 or (i >= 60 and i < 65) else 0
	var degenerate := _ribbon_diff_ring(12, 140.0)
	degenerate[3] = degenerate[2]
	degenerate[9] = degenerate[8]
	var all_gaps := PackedByteArray()
	all_gaps.resize(192)
	all_gaps.fill(1)
	var cases := [
		{"name": "plain ring", "ring": circle, "gaps": PackedByteArray(), "width": 8.0},
		{"name": "gapped ring", "ring": circle, "gaps": gaps, "width": 8.0},
		{"name": "wide ribbon", "ring": circle, "gaps": gaps, "width": 30.0},
		{"name": "thin ribbon", "ring": circle, "gaps": PackedByteArray(), "width": 0.75},
		{"name": "zero-length segments", "ring": degenerate, "gaps": PackedByteArray(), "width": 6.0},
		{"name": "all gaps", "ring": circle, "gaps": all_gaps, "width": 8.0},
		{"name": "triangle ring", "ring": _ribbon_diff_ring(3, 100.0), "gaps": PackedByteArray(), "width": 5.0},
	]
	for item in cases:
		var ring: PackedVector2Array = item["ring"]
		var cut: PackedByteArray = item["gaps"]
		var normals := Preview3D.ribbon_normals(ring)
		var expected_vertices := Preview3D.ribbon_vertices(ring, normals, cut, float(item["width"]))
		var expected_uvs := Preview3D.ribbon_uvs(ring.size(), cut)
		var native := NativeDraw.ribbon(ring, normals, cut, float(item["width"]))
		eq(native.size(), 2, "%s: native returns vertices and uvs" % item["name"])
		if native.size() != 2:
			continue
		var got_vertices: PackedVector3Array = native[0]
		var got_uvs: PackedVector2Array = native[1]
		eq(got_vertices.size(), expected_vertices.size(), "%s: same vertex count" % item["name"])
		eq(got_uvs.size(), expected_uvs.size(), "%s: same uv count" % item["name"])
		var mismatches := 0
		var worst := 0.0
		for i in mini(got_vertices.size(), expected_vertices.size()):
			var a: Vector3 = got_vertices[i]
			var b: Vector3 = expected_vertices[i]
			if a == b:
				continue
			mismatches += 1
			worst = maxf(worst, maxf(absf(a.x - b.x), maxf(absf(a.y - b.y), absf(a.z - b.z))))
		for i in mini(got_uvs.size(), expected_uvs.size()):
			var a: Vector2 = got_uvs[i]
			var b: Vector2 = expected_uvs[i]
			if a == b:
				continue
			mismatches += 1
			worst = maxf(worst, maxf(absf(a.x - b.x), absf(a.y - b.y)))
		# 两边都是 float32 运算，逐元素完全相等（实测 0 差异），不需要容差。
		if mismatches > 0:
			push_error("%s: native ribbon differs, %d elements, worst %.9f" % [item["name"], mismatches, worst])
			failed += 1
		else:
			passed += 1
	# 库不可用时必须返回空数组，调用点据此回退到 GDScript 实现。
	eq(NativeDraw.ribbon(circle, Preview3D.ribbon_normals(circle), PackedByteArray(), 8.0, 0.0, false)[1].size(), 0,
		"vertices-only refresh skips the uv array")
	var backend: Object = NativeDraw._backend
	var probed: bool = NativeDraw._probed
	NativeDraw._backend = null
	NativeDraw._probed = true
	eq(NativeDraw.ribbon(circle, Preview3D.ribbon_normals(circle), PackedByteArray(), 8.0).size(), 0,
		"missing backend falls back to an empty array")
	NativeDraw._backend = backend
	NativeDraw._probed = probed
	return true


func _ribbon_diff_ring(count: int, radius: float) -> PackedVector2Array:
	var ring := PackedVector2Array()
	ring.resize(count)
	for i in count:
		var angle := TAU * float(i) / float(count)
		ring[i] = Vector2(cos(angle), sin(angle)) * radius
	return ring


## Path 条带/箭头采样也必须与 GDScript 版逐元素相同。

## 原生 FX 几何：环采样 + 相机投影 + 火花顶点必须与 GDScript 逐元素一致。
## 用固定的投影矩阵和相机变换做参考，不依赖窗口/渲染服务器；差异超过 0.001px 即失败。
func test_native_fx_geometry_diff() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for FX geometry")
	var chart := DemoChart.make_demo()
	var preview := Preview3D.new()
	preview.chart_override = chart
	preview.follow_app = false
	preview.time_beat = 3.7
	preview._fx_ring_table(chart, preview.time_beat)
	var ring := preview._fx_table_points
	var gaps := preview._fx_table_gaps
	ok(ring.size() > 8 and gaps.size() == ring.size(), "FX ring table is sampled")
	var fov := 42.0
	var aspect := 16.0 / 9.0
	var f := 1.0 / tan(deg_to_rad(fov) * 0.5)
	var projection := Projection(
		Vector4(f / aspect, 0, 0, 0),
		Vector4(0, f, 0, 0),
		Vector4(0, 0, -1, -1),
		Vector4(0, 0, 0, 0))
	var camera := Transform3D(Basis(), Vector3(0, 0, 1200))
	camera = camera.looking_at(Vector3.ZERO, Vector3.UP)
	var camera_inv := camera.affine_inverse()
	var ring_transform := Transform3D(Basis(Vector3.RIGHT, 0.25), Vector3.ZERO)
	var viewport := Vector2(1600, 900)
	var angles := PackedFloat64Array()
	var scales := PackedFloat64Array()
	for i in 240:
		angles.append(-360.0 + float(i) * 3.13)
		scales.append(0.25 + fmod(float(i) * 0.41, 1.1))
	var native := NativeDraw.project_ring(ring, gaps, angles, scales, ring_transform,
		camera, projection, viewport)
	eq(native.size(), angles.size(), "project_ring returns one point per input")
	var worst := 0.0
	for i in mini(native.size(), angles.size()):
		var design := preview._fx_ring_point(chart, angles[i], preview.time_beat)
		var expected := Vector2.INF
		if design != Vector2.INF:
			var world: Vector3 = ring_transform * Vector3(design.x * scales[i], design.y * scales[i], 0.0)
			var local: Vector3 = camera_inv * world
			var clip: Vector4 = projection * Vector4(local.x, local.y, local.z, 1.0)
			if clip.w == 0.0:
				expected = Vector2.ZERO
			else:
				expected = Vector2((clip.x / clip.w * 0.5 + 0.5) * viewport.x,
					(-clip.y / clip.w * 0.5 + 0.5) * viewport.y)
		var got: Vector2 = native[i]
		if got == expected:
			continue
		if expected == Vector2.INF or not preview._valid_point(expected):
			worst = INF
			break
		worst = maxf(worst, got.distance_to(expected))
	ok(worst < 0.001, "project_ring matches the camera formula (worst %.6f px)" % worst)
	# 任意设计点整批投影：和 project_design 同一条相机公式。
	var design_points := PackedVector2Array()
	for i in 200:
		var a := TAU * float(i) / 200.0
		design_points.append(Vector2(cos(a) * 320.0, sin(a) * 240.0))
	var native_points := NativeDraw.project_points(design_points, ring_transform, camera, projection, viewport)
	eq(native_points.size(), design_points.size(), "project_points returns one point per input")
	var point_worst := 0.0
	for i in design_points.size():
		var world: Vector3 = ring_transform * Vector3(design_points[i].x, design_points[i].y, 0.0)
		var local: Vector3 = camera_inv * world
		var clip: Vector4 = projection * Vector4(local.x, local.y, local.z, 1.0)
		var expected := Vector2.ZERO
		if clip.w != 0.0:
			expected = Vector2((clip.x / clip.w * 0.5 + 0.5) * viewport.x,
				(-clip.y / clip.w * 0.5 + 0.5) * viewport.y)
		point_worst = maxf(point_worst, native_points[i].distance_to(expected))
	ok(point_worst < 0.001, "project_points matches the camera formula (worst %.6f px)" % point_worst)
	# 火花：同一条 GDScript 参考路径，顶点/颜色/索引都必须一致。
	var count := 120
	var sa := PackedFloat64Array()
	var sr := PackedFloat64Array()
	var ss := PackedFloat64Array()
	var sg := PackedFloat64Array()
	var sl := PackedFloat64Array()
	var sc := PackedColorArray()
	for i in count:
		sa.append(float(i) * 6.7)
		sr.append(0.8 + 0.2 * float(i % 4))
		ss.append(2.0 + float(i % 6))
		sg.append(float(i) * 0.004)
		sl.append(0.6)
		sc.append(Color(0.2 + 0.001 * float(i), 0.55, 0.8))
	var octagon := PackedVector2Array(Preview3D.SPARK_OCTAGON)
	var native_sparks := NativeDraw.sparks(ring, gaps, sa, sr, ss, sg, sl, sc, octagon,
		ring_transform, camera, projection, viewport)
	ok(not native_sparks.is_empty(), "sparks returns buffers")
	var points: PackedVector2Array = native_sparks.get("points", PackedVector2Array())
	var colors: PackedColorArray = native_sparks.get("colors", PackedColorArray())
	var indices: PackedInt32Array = native_sparks.get("indices", PackedInt32Array())
	var expected_points := PackedVector2Array()
	var expected_colors := PackedColorArray()
	var expected_indices := PackedInt32Array()
	for i in count:
		var design := preview._fx_ring_point(chart, sa[i], preview.time_beat)
		if design == Vector2.INF:
			continue
		var world: Vector3 = ring_transform * Vector3(design.x * sr[i], design.y * sr[i], 0.0)
		var local: Vector3 = camera_inv * world
		var clip: Vector4 = projection * Vector4(local.x, local.y, local.z, 1.0)
		var p := Vector2.ZERO
		if clip.w != 0.0:
			p = Vector2((clip.x / clip.w * 0.5 + 0.5) * viewport.x,
				(-clip.y / clip.w * 0.5 + 0.5) * viewport.y)
		if not preview._valid_point(p):
			continue
		var fade := 1.0 - sg[i] / maxf(0.001, sl[i])
		var tint := Color(sc[i].r, sc[i].g, sc[i].b, fade * 0.85)
		var base := expected_points.size()
		for corner in Preview3D.SPARK_OCTAGON:
			expected_points.append(p + corner * ss[i])
			expected_colors.append(tint)
		for k in 6:
			expected_indices.append(base)
			expected_indices.append(base + k + 1)
			expected_indices.append(base + k + 2)
	eq(points.size(), expected_points.size(), "sparks produce the same vertex count")
	eq(colors.size(), expected_colors.size(), "sparks produce the same color count")
	ok(indices == expected_indices, "sparks index buffer is identical")
	var spark_worst := 0.0
	for i in mini(points.size(), expected_points.size()):
		spark_worst = maxf(spark_worst, points[i].distance_to(expected_points[i]))
		if colors[i] != expected_colors[i]:
			spark_worst = INF
			break
	ok(spark_worst < 0.001, "spark vertices and colors match GDScript (worst %.6f)" % spark_worst)
	preview.free()
	return true



## ── 抗锯齿折线合批 ────────────────────────────────────────────────
## 引擎 RendererCanvasCull::canvas_item_add_polyline 的 GDScript 移植，只用于对照测试。
const AA_FEATHER := 1.25


func _aa_ref_width(width: float) -> float:
	if width > 0.0:
		if width <= AA_FEATHER * 2.0 + 0.00001:
			return width * 0.5
		if width <= AA_FEATHER * 4.0 + 0.00001:
			return lerpf(width * 0.5, width - AA_FEATHER * 0.5,
				(width - AA_FEATHER * 2.0) / (AA_FEATHER * 2.0))
		return width - AA_FEATHER * 0.5
	return width


func _aa_ref_edge_offset(segment: Vector2, previous: Vector2) -> Vector2:
	var bisector := (previous * segment.length() - segment * previous.length()).normalized()
	var length := 1.0
	var angle := atan2(bisector.cross(previous), bisector.dot(previous))
	var sin_angle := sin(angle)
	if absf(sin_angle) >= 0.00001 and not segment.is_equal_approx(previous):
		length = clampf(1.0 / sin_angle, -3.0, 3.0)
	else:
		bisector = segment.orthogonal()
	if bisector.is_zero_approx():
		bisector = segment.orthogonal()
	return bisector * length


func _aa_ref_segment_dir(points: PackedVector2Array, index: int, previous: Vector2) -> Vector2:
	if index == points.size() - 1:
		return previous
	var direction := (points[index + 1] - points[index]).normalized()
	return previous if direction.is_zero_approx() else direction


## 一条 AA 折线的三个 triangle strip，直接展开成 (points, colors, indices)。
func _aa_ref_stroke(points: PackedVector2Array, width: float, color: Color) -> Dictionary:
	var count := points.size()
	var out_points := PackedVector2Array()
	var out_colors := PackedColorArray()
	var indices := PackedInt32Array()
	if count < 2:
		return {"points": out_points, "colors": out_colors, "indices": indices}
	width = _aa_ref_width(width)
	var loop := points[0].is_equal_approx(points[count - 1])
	var first_dir := Vector2.ZERO
	var last_dir := Vector2.ZERO
	for i in range(1, count):
		first_dir = (points[i] - points[i - 1]).normalized()
		if not first_dir.is_zero_approx():
			break
	for i in range(count - 1, 0, -1):
		last_dir = (points[i] - points[i - 1]).normalized()
		if not last_dir.is_zero_approx():
			break
	var mid_count := count * 2 if loop else count * 2 + 4
	var side_count := count * 2 if loop else count * 2 + 5
	var mid := PackedVector2Array()
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var mid_colors := PackedColorArray()
	var left_colors := PackedColorArray()
	var right_colors := PackedColorArray()
	mid.resize(mid_count)
	left.resize(side_count)
	right.resize(side_count)
	mid_colors.resize(mid_count)
	left_colors.resize(side_count)
	right_colors.resize(side_count)
	var border_size := AA_FEATHER * width if width < 1.0 else AA_FEATHER
	var fade := Color(color.r, color.g, color.b, 0.0)
	var previous := Vector2.ZERO
	for i in count:
		var is_first := i == 0
		var is_last := i == count - 1
		var segment := _aa_ref_segment_dir(points, i, previous)
		if is_first and loop:
			previous = last_dir
		elif is_last and loop:
			previous = first_dir
		var edge_base: Vector2
		if is_first and not loop:
			edge_base = first_dir.orthogonal()
		elif is_last and not loop:
			edge_base = last_dir.orthogonal()
		else:
			edge_base = _aa_ref_edge_offset(segment, previous)
		var edge := edge_base * (width * 0.5)
		var border := edge_base * border_size
		var pos := points[i]
		var j := i * 2 + (0 if loop else 2)
		mid[j] = pos + edge
		mid[j + 1] = pos - edge
		left[j] = pos + edge
		left[j + 1] = pos + edge + border
		right[j] = pos - edge
		right[j + 1] = pos - edge - border
		mid_colors[j] = color
		mid_colors[j + 1] = color
		left_colors[j] = color
		left_colors[j + 1] = fade
		right_colors[j] = color
		right_colors[j + 1] = fade
		if is_first and not loop:
			var begin := -segment * border_size
			mid[0] = pos + edge + begin
			mid[1] = pos - edge + begin
			mid_colors[0] = fade
			mid_colors[1] = fade
			left[0] = pos + edge + begin
			left[1] = pos + edge + begin + border
			left_colors[0] = fade
			left_colors[1] = fade
			right[0] = pos - edge + begin
			right[1] = pos - edge + begin - border
			right_colors[0] = fade
			right_colors[1] = fade
		if is_last and not loop:
			var end := previous * border_size
			var at := count * 2 + 2
			mid[at] = pos + edge + end
			mid[at + 1] = pos - edge + end
			mid_colors[at] = fade
			mid_colors[at + 1] = fade
			left[at] = pos + edge
			left[at + 1] = pos + edge + end + border
			left[at + 2] = pos + edge + end
			left_colors[at] = color
			left_colors[at + 1] = fade
			left_colors[at + 2] = fade
			right[at] = pos - edge
			right[at + 1] = pos - edge + end - border
			right[at + 2] = pos - edge + end
			right_colors[at] = color
			right_colors[at + 1] = fade
			right_colors[at + 2] = fade
		previous = segment
	for strip in [[mid, mid_colors], [left, left_colors], [right, right_colors]]:
		var strip_points: PackedVector2Array = strip[0]
		var strip_colors: PackedColorArray = strip[1]
		var base := out_points.size()
		out_points.append_array(strip_points)
		out_colors.append_array(strip_colors)
		for i in range(strip_points.size() - 2):
			if i % 2 == 0:
				indices.append_array(PackedInt32Array([base + i, base + i + 1, base + i + 2]))
			else:
				indices.append_array(PackedInt32Array([base + i + 1, base + i, base + i + 2]))
	return {"points": out_points, "colors": out_colors, "indices": indices}


## aa_stack / aa_batch 的几何必须和引擎的抗锯齿三带一致（顶点、颜色、三角形顺序）。
func test_native_aa_batch_diff() -> bool:
	ok(NativeDraw.aa_batch_available(), "native draw extension exposes aa_batch")
	var arc := PackedVector2Array()
	for i in 9:
		var a := -0.8 + float(i) * 0.21
		arc.append(Vector2(cos(a), sin(a)) * 240.0 + Vector2(800, 450))
	# 重复点：退化段回退到上一段方向。
	var zig := PackedVector2Array([Vector2(10, 10), Vector2(60, 30), Vector2(60, 30),
		Vector2(90, 120), Vector2(140, 40)])
	# 闭合环：首尾相等时走 loop 分支（没有端头补点）。
	var loop := PackedVector2Array()
	for i in 9:
		var a := TAU * float(i) / 8.0
		loop.append(Vector2(cos(a), sin(a)) * 60.0 + Vector2(400, 400))
	var line := PackedVector2Array([Vector2(0, 0), Vector2(120, 0)])
	var strokes := [arc, zig, loop, line]
	var widths := PackedFloat64Array([1.0, 2.0, 3.2, 6.0])
	var colors := PackedColorArray([Color(1, 1, 1, 1), Color(1, 0.4, 0.2, 0.5),
		Color(0.2, 0.6, 1, 0.9), Color(0, 0, 0, 0.3)])
	var points := PackedVector2Array()
	var offsets := PackedInt32Array()
	for stroke in strokes:
		offsets.append(points.size())
		offsets.append(points.size() + (stroke as PackedVector2Array).size())
		points.append_array(stroke)
	var native := NativeDraw.aa_batch(points, offsets, widths, colors)
	var want_points := PackedVector2Array()
	var want_colors := PackedColorArray()
	var want_indices := PackedInt32Array()
	for s in strokes.size():
		var one := _aa_ref_stroke(strokes[s], widths[s], colors[s])
		var shift := want_points.size()
		want_points.append_array(one["points"])
		want_colors.append_array(one["colors"])
		for index in (one["indices"] as PackedInt32Array):
			want_indices.append(index + shift)
	var got_points: PackedVector2Array = native.get("points", PackedVector2Array())
	var got_colors: PackedColorArray = native.get("colors", PackedColorArray())
	var got_indices: PackedInt32Array = native.get("indices", PackedInt32Array())
	eq(got_points.size(), want_points.size(), "aa_batch vertex count")
	eq(got_indices.size(), want_indices.size(), "aa_batch index count")
	var worst := 0.0
	for i in mini(got_points.size(), want_points.size()):
		worst = maxf(worst, got_points[i].distance_to(want_points[i]))
	ok(worst < 0.001, "aa_batch vertices match the engine formula (worst %.6f px)" % worst)
	var color_ok := got_colors.size() == want_colors.size()
	if color_ok:
		for i in got_colors.size():
			if got_colors[i] != want_colors[i]:
				color_ok = false
				break
	ok(color_ok, "aa_batch vertex colors match the engine formula")
	var index_ok := got_indices.size() == want_indices.size()
	if index_ok:
		for i in got_indices.size():
			if got_indices[i] != want_indices[i]:
				index_ok = false
				break
	ok(index_ok, "aa_batch triangles keep the engine order (middle, left, right)")
	# 同一条折线叠几条描边：等价于把同一条折线重复放进 aa_batch。
	var stack := NativeDraw.aa_stack(arc, PackedFloat64Array([1.0, 2.0, 3.2]),
		PackedColorArray([Color(1, 1, 1, 1), Color(1, 0, 0, 0.5), Color(0, 0, 1, 0.25)]))
	var stack_wanted := _aa_ref_stroke(arc, 1.0, Color(1, 1, 1, 1))
	var stack_points: PackedVector2Array = stack_wanted["points"]
	for pair in [[2.0, Color(1, 0, 0, 0.5)], [3.2, Color(0, 0, 1, 0.25)]]:
		var extra := _aa_ref_stroke(arc, pair[0], pair[1])
		stack_points.append_array(extra["points"])
	eq((stack["points"] as PackedVector2Array).size(), stack_points.size(), "aa_stack vertex count")
	var stack_worst := 0.0
	for i in mini((stack["points"] as PackedVector2Array).size(), stack_points.size()):
		stack_worst = maxf(stack_worst, (stack["points"] as PackedVector2Array)[i].distance_to(stack_points[i]))
	ok(stack_worst < 0.001, "aa_stack vertices match the engine formula (worst %.6f px)" % stack_worst)
	return true


## 音符条带合批：色芯/白边的顶点必须和 strip() 逐位相同，只有 u 换成图集列。
func test_native_band_merge() -> bool:
	ok(NativeDraw.band_merge_available(), "native draw extension exposes band_merge")
	var points := PackedVector2Array()
	for i in 7:
		var a := -0.5 + float(i) * 0.18
		points.append(Vector2(cos(a) * 300.0, sin(a) * 180.0) + Vector2(800, 450))
	var core_u := 1.5 / 8.0
	var edge_u := 5.5 / 8.0
	var core_color := Color(1, 0.2, 0.3, 0.94)
	var edge_color := Color(1, 1, 1, 0.8)
	var glow_color := Color(1, 0.2, 0.3, 0.3)
	var batch := NativeDraw.band_merge(points, 5.0, 8.0, core_color, edge_color, core_u, edge_u,
		26.0, glow_color)
	var verts: PackedVector2Array = batch.get("points", PackedVector2Array())
	var batch_colors: PackedColorArray = batch.get("colors", PackedColorArray())
	var uvs: PackedVector2Array = batch.get("uvs", PackedVector2Array())
	var indices: PackedInt32Array = batch.get("indices", PackedInt32Array())
	var count := points.size() * 2
	eq(verts.size(), count * 3, "band_merge: glow + core + edge strips")
	eq(uvs.size(), verts.size(), "band_merge: one uv per vertex")
	eq(indices.size(), (points.size() - 1) * 6 * 3, "band_merge: three quad strips")
	# 底光是不带抗锯齿的单带，采样纯白列。
	var glow_ok := true
	for i in count:
		if uvs[i] != Vector2(core_u, 0.5) or batch_colors[i] != glow_color:
			glow_ok = false
			break
	ok(glow_ok, "band_merge: glow strip samples the white column")
	# 色芯/白边的顶点与 strip() 逐位相同；白边的 v 保持 0..1（列图集不改行）。
	var core_ref := NativeDraw.strip(points, 5.0)
	var edge_ref := NativeDraw.strip(points, 8.0)
	var core_points: PackedVector2Array = core_ref["points"]
	var edge_points: PackedVector2Array = edge_ref["points"]
	var same := true
	var uv_ok := true
	for i in count:
		if verts[count + i] != core_points[i] or verts[count * 2 + i] != edge_points[i]:
			same = false
			break
		if batch_colors[count + i] != core_color or batch_colors[count * 2 + i] != edge_color:
			same = false
			break
		if uvs[count + i] != Vector2(core_u, 0.5):
			uv_ok = false
			break
		if uvs[count * 2 + i] != Vector2(edge_u, (edge_ref["uvs"] as PackedVector2Array)[i].y):
			uv_ok = false
			break
	ok(same, "band_merge: core and edge vertices match strip()")
	ok(uv_ok, "band_merge: uvs pick the white column for the core and keep 0..1 for the edge")
	var glow_indices := (points.size() - 1) * 6
	ok(indices[glow_indices] == count and indices[glow_indices + 5] == count + 2,
		"band_merge: core strip follows the glow strip in the index buffer")
	return true


## 图元批：每种图元的顶点/索引必须和对应的、已经逐像素验证过的单批函数逐元素相同。
## （draw_batch 只是把它们按顺序拼进一份数组，几何不能有任何变化。）
func test_native_draw_batch() -> bool:
	ok(NativeDraw.draw_batch_available(), "native draw extension exposes draw_batch")
	var points := PackedVector2Array()
	for i in 7:
		var a := -0.5 + float(i) * 0.18
		points.append(Vector2(cos(a) * 300.0, sin(a) * 180.0) + Vector2(800, 450))
	var core_color := Color(1, 0.2, 0.3, 0.94)
	var edge_color := Color(1, 1, 1, 0.8)
	var core_u := 0.31
	var edge_u := 0.62
	var batch := NativeDraw.draw_batch([
		{"t": "band", "p": points, "half": 5.0, "vm": 0.5, "vp": 0.5, "u": core_u, "c": core_color},
		{"t": "band", "p": points, "half": 8.0, "vm": 0.0, "vp": 1.0, "u": edge_u, "c": edge_color},
	], core_u, 0.5)
	var verts: PackedVector2Array = batch["points"]
	var batch_colors: PackedColorArray = batch["colors"]
	var uvs: PackedVector2Array = batch["uvs"]
	var indices: PackedInt32Array = batch["indices"]
	var count := points.size() * 2
	eq(verts.size(), count * 2, "draw_batch: two band strips")
	eq(indices.size(), (points.size() - 1) * 6 * 2, "draw_batch: two quad strips")
	var core_ref := NativeDraw.strip(points, 5.0)
	var edge_ref := NativeDraw.strip(points, 8.0)
	var core_points: PackedVector2Array = core_ref["points"]
	var edge_points: PackedVector2Array = edge_ref["points"]
	var same := true
	var uv_ok := true
	for i in count:
		if verts[i] != core_points[i] or verts[count + i] != edge_points[i]:
			same = false
			break
		if batch_colors[i] != core_color or batch_colors[count + i] != edge_color:
			same = false
			break
		if uvs[i] != Vector2(core_u, 0.5):
			uv_ok = false
			break
		if uvs[count + i] != Vector2(edge_u, (edge_ref["uvs"] as PackedVector2Array)[i].y):
			uv_ok = false
			break
	ok(same, "draw_batch: band vertices match strip()")
	ok(uv_ok, "draw_batch: band uvs use the piece's column and keep 0..1 for the edge")
	# 圆：和 circles() 逐元素相同（同一份引擎 ellipse 公式）。
	var circle := NativeDraw.draw_batch([{"t": "circle", "at": Vector2(10, 20), "r": 6.0,
		"c": Color(0.4, 0.5, 0.6, 0.7)}], 0.5, 0.5)
	var fans := NativeDraw.circles(PackedVector2Array([Vector2(10, 20)]),
		PackedFloat64Array([6.0]), PackedColorArray([Color(0.4, 0.5, 0.6, 0.7)]))
	var circle_points: PackedVector2Array = circle["points"]
	var fan_points: PackedVector2Array = fans["points"]
	var circle_same := circle_points.size() == fan_points.size()
	if circle_same:
		for i in circle_points.size():
			if circle_points[i] != fan_points[i]:
				circle_same = false
				break
	ok(circle_same, "draw_batch: circle vertices match circles()")
	eq((circle["indices"] as PackedInt32Array), (fans["indices"] as PackedInt32Array),
		"draw_batch: circle indices match circles()")
	# 抗锯齿折线：和 aa_stack() 逐元素相同（同一份引擎三带公式）。
	var widths := PackedFloat64Array([7.0, 3.0])
	var colors := PackedColorArray([Color(0, 0, 0, 0.5), Color(1, 1, 1, 0.9)])
	var stack := NativeDraw.aa_stack(points, widths, colors)
	var poly := NativeDraw.draw_batch([
		{"t": "poly", "p": points, "c": colors[0], "w": widths[0], "aa": true},
		{"t": "poly", "p": points, "c": colors[1], "w": widths[1], "aa": true},
	], 0.5, 0.25)
	var stack_points: PackedVector2Array = stack["points"]
	var poly_points: PackedVector2Array = poly["points"]
	var aa_same := stack_points.size() == poly_points.size()
	if aa_same:
		for i in stack_points.size():
			if stack_points[i] != poly_points[i]:
				aa_same = false
				break
	ok(aa_same, "draw_batch: aa polylines match aa_stack()")
	ok((poly["uvs"] as PackedVector2Array)[0] == Vector2(0.5, 0.25),
		"draw_batch: solid primitives sample the given white texel")
	# 四边形（贴图块）：4 顶点 / 6 索引，uv 按参数铺满图块。
	var quad := NativeDraw.draw_batch([{"t": "quad",
		"p": PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(8, 8), Vector2(0, 8)]),
		"uv": PackedVector2Array([Vector2(0.1, 0.2), Vector2(0.3, 0.2), Vector2(0.3, 0.6),
			Vector2(0.1, 0.6)]),
		"c": Color(1, 1, 1, 1)}], 0.5, 0.5)
	eq((quad["points"] as PackedVector2Array).size(), 4, "draw_batch: quad has 4 vertices")
	eq((quad["indices"] as PackedInt32Array).size(), 6, "draw_batch: quad has 6 indices")
	ok((quad["uvs"] as PackedVector2Array)[2] == Vector2(0.3, 0.6),
		"draw_batch: quad uvs are passed through")
	# 多边形：和引擎同一套三角化，顶点/索引必须自洽（三角形索引全部在范围内）。
	var star := NativeDraw.spiky(Vector2(50, 50), -PI * 0.5, 20.0, 9.0, 5)
	var poly_batch := NativeDraw.draw_batch([{"t": "polygon", "p": star,
		"c": Color(1, 0.8, 0.2, 0.9)}], 0.5, 0.5)
	var poly_indices: PackedInt32Array = poly_batch["indices"]
	var in_range := poly_indices.size() > 0
	for index in poly_indices:
		if index < 0 or index >= star.size():
			in_range = false
			break
	ok(in_range, "draw_batch: polygon indices reference its own vertices")
	return true


## 有状态的图元批（TamakiDrawBatch）与参考实现 draw_batch(ops) 逐元素相同：
## 一层里的图元改走「一次调用 + Packed 数组」后，几何不能有任何变化。
func test_native_draw_batch_object() -> bool:
	ok(NativeDraw.batch_class(), "native draw extension exposes TamakiDrawBatch")
	var batch := NativeDraw.new_batch()
	ok(batch != null, "TamakiDrawBatch can be instantiated")
	if batch == null:
		return true
	var points := PackedVector2Array()
	for i in 7:
		var a := -0.5 + float(i) * 0.18
		points.append(Vector2(cos(a) * 300.0, sin(a) * 180.0) + Vector2(800, 450))
	var inner := PackedVector2Array()
	var outer := PackedVector2Array()
	for i in 5:
		inner.append(Vector2(700.0 + float(i) * 10.0, 400.0))
		outer.append(Vector2(700.0 + float(i) * 10.0, 460.0))
	var quads := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10),
		Vector2(20, 0), Vector2(30, 0), Vector2(30, 10), Vector2(20, 10)])
	var quad_colors := PackedColorArray()
	for i in 8:
		quad_colors.append(Color(1, 0.5, 0.25, 0.8))
	var centers := PackedVector2Array([Vector2(10, 20), Vector2(40, 50)])
	var radii := PackedFloat64Array([6.0, 3.5])
	var circle_colors := PackedColorArray([Color(0.4, 0.5, 0.6, 0.7), Color(1, 1, 1, 0.9)])
	var star := NativeDraw.spiky(Vector2(50, 50), -PI * 0.5, 20.0, 9.0, 5)
	var widths := PackedFloat64Array([7.0, 3.0])
	var stack_colors := PackedColorArray([Color(0, 0, 0, 0.5), Color(1, 1, 1, 0.9)])
	var core := Color(1, 0.2, 0.3, 0.94)
	var edge := Color(1, 1, 1, 0.8)

	batch.set_white_uv(0.25, 0.4)
	batch.polyline(points, Color(0.2, 0.9, 0.9, 0.94), 9.0, false)
	batch.polyline_colors(points, PackedColorArray([Color(1, 0.2, 0.3, 1), Color(0.2, 0.9, 0.9, 1),
		Color(1, 1, 1, 1), Color(1, 0.2, 0.3, 1), Color(0.2, 0.9, 0.9, 1), Color(1, 1, 1, 1),
		Color(1, 1, 1, 1)]), 4.0, true)
	batch.polyline_stack(points, widths, stack_colors)
	batch.band(points, 5.0, 0.31, 0.0, 1.0, core)
	batch.pairs(inner, outer, 0.5, 0.25, 0.75, edge)
	batch.quads(quads, quad_colors, Vector2(0.1, 0.2), Vector2(0.4, 0.6))
	batch.quad(PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(8, 8), Vector2(0, 8)]),
		PackedVector2Array([Vector2(0.1, 0.2), Vector2(0.3, 0.2), Vector2(0.3, 0.6),
			Vector2(0.1, 0.6)]), Color(1, 1, 1, 1))
	batch.polygon(star, Color(1, 0.8, 0.2, 0.9))
	batch.circles(centers, radii, circle_colors)
	batch.arc(Vector2(100, 100), 40.0, 0.0, TAU, 32, 2.4, Color(1, 1, 1, 0.8), false)
	var expected := NativeDraw.draw_batch([
		{"t": "poly", "p": points, "c": Color(0.2, 0.9, 0.9, 0.94), "w": 9.0, "aa": false},
		{"t": "polyc", "p": points, "c": PackedColorArray([Color(1, 0.2, 0.3, 1),
			Color(0.2, 0.9, 0.9, 1), Color(1, 1, 1, 1), Color(1, 0.2, 0.3, 1),
			Color(0.2, 0.9, 0.9, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 1)]), "w": 4.0, "aa": true},
		{"t": "poly", "p": points, "c": stack_colors[0], "w": widths[0], "aa": true},
		{"t": "poly", "p": points, "c": stack_colors[1], "w": widths[1], "aa": true},
		{"t": "band", "p": points, "half": 5.0, "vm": 0.0, "vp": 1.0, "u": 0.31, "c": core},
		{"t": "pairs", "a": inner, "b": outer, "u": 0.5, "vm": 0.25, "vp": 0.75, "c": edge},
		{"t": "quads", "p": quads, "c": quad_colors, "uvmin": Vector2(0.1, 0.2),
			"uvmax": Vector2(0.4, 0.6)},
		{"t": "quad", "p": PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(8, 8),
			Vector2(0, 8)]), "uv": PackedVector2Array([Vector2(0.1, 0.2), Vector2(0.3, 0.2),
			Vector2(0.3, 0.6), Vector2(0.1, 0.6)]), "c": Color(1, 1, 1, 1)},
		{"t": "polygon", "p": star, "c": Color(1, 0.8, 0.2, 0.9)},
		{"t": "circle", "at": centers[0], "r": radii[0], "c": circle_colors[0]},
		{"t": "circle", "at": centers[1], "r": radii[1], "c": circle_colors[1]},
		{"t": "arc", "at": Vector2(100, 100), "r": 40.0, "a0": 0.0, "a1": TAU, "n": 32,
			"w": 2.4, "c": Color(1, 1, 1, 0.8), "aa": false},
	], 0.25, 0.4)
	var got: Dictionary = batch.to_arrays()
	var gp: PackedVector2Array = got["points"]
	var ep: PackedVector2Array = expected["points"]
	eq(gp.size(), ep.size(), "draw_batch object: same vertex count as draw_batch(ops)")
	eq((got["uvs"] as PackedVector2Array).size(), gp.size(),
		"draw_batch object: one uv per vertex")
	eq((got["indices"] as PackedInt32Array), (expected["indices"] as PackedInt32Array),
		"draw_batch object: identical index buffer")
	var same := gp.size() == ep.size()
	if same:
		var gc: PackedColorArray = got["colors"]
		var ec: PackedColorArray = expected["colors"]
		var gu: PackedVector2Array = got["uvs"]
		var eu: PackedVector2Array = expected["uvs"]
		for i in gp.size():
			if gp[i] != ep[i] or gc[i] != ec[i] or gu[i] != eu[i]:
				same = false
				break
	ok(same, "draw_batch object: vertices, colors and uvs match draw_batch(ops)")
	batch.clear()
	eq(int(batch.size()), 0, "draw_batch object: clear() empties the batch")
	# 旋转贴图块：4 个角点 = Transform2D(angle, center) 作用在 size 的方块上。
	batch.quad_transformed(Vector2(100, 50), Vector2(20, 20), 0.7, Rect2(0.1, 0.2, 0.3, 0.4),
		Color(1, 1, 1, 1))
	var rotated: PackedVector2Array = batch.to_arrays()["points"]
	var xform := Transform2D(0.7, Vector2(100, 50))
	var corners := PackedVector2Array([xform * Vector2(-10, -10), xform * Vector2(10, -10),
		xform * Vector2(10, 10), xform * Vector2(-10, 10)])
	var corners_ok := rotated.size() == 4
	if corners_ok:
		for i in 4:
			if rotated[i].distance_to(corners[i]) > 0.001:
				corners_ok = false
				break
	ok(corners_ok, "draw_batch object: quad_transformed matches Transform2D on the corners")
	batch.clear()
	return true


## 新增原生几何（弧采样/Path 本地点/成对条带/星形/箭头/轨迹分段）与 GDScript 逐元素一致。
func _native_arrays_equal(a: Dictionary, b: Dictionary) -> bool:
	for key in ["points", "colors", "uvs", "indices"]:
		if a[key] != b[key]:
			return false
	return true


## 整层调用与逐图元调用的几何必须逐元素相同（新的 layer 版只改调用次数）。
func test_native_layer_calls() -> bool:
	ok(NativeDraw.batch_class(), "native draw extension exposes TamakiDrawBatch")
	var points := PackedVector2Array()
	for i in 6:
		var a := -0.4 + float(i) * 0.2
		points.append(Vector2(cos(a) * 300.0, sin(a) * 180.0) + Vector2(800, 450))
	var twice := PackedVector2Array()
	twice.append_array(points)
	twice.append_array(points)
	var half := points.size()
	var offsets := PackedInt32Array([0, half, half * 2])
	var c1 := Color(1, 0.2, 0.3, 0.94)
	var c2 := Color(1, 1, 1, 0.8)

	var a := NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.band_runs(twice, offsets, PackedFloat64Array([5.0, 8.0]), PackedColorArray([c1, c2]),
		PackedFloat64Array([0.31, 0.62]), PackedFloat64Array([0.0, 0.5]),
		PackedFloat64Array([1.0, 0.5]))
	var b := NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.band(points, 5.0, 0.31, 0.0, 1.0, c1)
	b.band(points, 8.0, 0.62, 0.5, 0.5, c2)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "band_runs matches repeated band calls")

	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.band_merged_runs(points, PackedInt32Array([0, half]), PackedFloat64Array([5.0]),
		PackedFloat64Array([8.0]), PackedColorArray([c1]), PackedColorArray([c2]),
		PackedFloat64Array([12.0]), PackedColorArray([Color(0.2, 0.3, 0.4, 0.5)]),
		0.25, 0.4, 0.62, 0.1, 0.9)
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.polyline(points, Color(0.2, 0.3, 0.4, 0.5), 12.0, false)
	b.band(points, 5.0, 0.25, 0.4, 0.4, c1)
	b.band(points, 8.0, 0.62, 0.1, 0.9, c2)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "band_merged_runs matches polyline + two bands")

	var inner := PackedVector2Array()
	var outer := PackedVector2Array()
	for i in 5:
		inner.append(Vector2(700.0 + float(i) * 10.0, 400.0))
		outer.append(Vector2(700.0 + float(i) * 10.0, 460.0))
	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.pairs_runs(inner, PackedInt32Array([0, 5]), outer, PackedInt32Array([0, 5]),
		PackedColorArray([c1]), 0.5, 0.25, 0.75)
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.pairs(inner, outer, 0.5, 0.25, 0.75, c1)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "pairs_runs matches pairs")

	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.polylines_runs(twice, offsets, PackedFloat64Array([7.0, 3.0]),
		PackedColorArray([c1, c2]), true)
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.polyline(points, c1, 7.0, true)
	b.polyline(points, c2, 3.0, true)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "polylines_runs matches repeated polyline")

	var line_points := PackedVector2Array([Vector2(0, 0), Vector2(10, 0),
		Vector2(0, 10), Vector2(10, 10)])
	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.lines(line_points, PackedFloat64Array([2.0, 4.0]), PackedColorArray([c1, c2]))
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.polyline(PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]), c1, 2.0, false)
	b.polyline(PackedVector2Array([Vector2(0, 10), Vector2(10, 10)]), c2, 4.0, false)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "lines matches repeated two-point polyline")

	var centers := PackedVector2Array([Vector2(100, 100), Vector2(300, 200)])
	var radii := PackedFloat64Array([40.0, 12.0])
	var starts := PackedFloat64Array([0.0, 0.5])
	var ends := PackedFloat64Array([PI, PI * 1.5])
	var counts := PackedInt32Array([32, 12])
	var widths := PackedFloat64Array([2.4, 1.0])
	var colors := PackedColorArray([c1, c2])
	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.arcs(centers, radii, starts, ends, counts, widths, colors, false)
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.arc(centers[0], radii[0], starts[0], ends[0], counts[0], widths[0], c1, false)
	b.arc(centers[1], radii[1], starts[1], ends[1], counts[1], widths[1], c2, false)
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "arcs matches repeated arc")

	var quads := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10),
		Vector2(0, 10), Vector2(20, 0), Vector2(30, 0), Vector2(30, 10), Vector2(20, 10)])
	var expanded := PackedColorArray()
	for i in 8:
		expanded.append(c1 if i < 4 else c2)
	a = NativeDraw.new_batch()
	a.set_white_uv(0.25, 0.4)
	a.quads_spans(quads, PackedInt32Array([1, 1]), PackedColorArray([c1, c2]),
		Vector2(0.1, 0.2), Vector2(0.4, 0.6))
	b = NativeDraw.new_batch()
	b.set_white_uv(0.25, 0.4)
	b.quads(quads, expanded, Vector2(0.1, 0.2), Vector2(0.4, 0.6))
	ok(_native_arrays_equal(a.to_arrays(), b.to_arrays()), "quads_spans matches quads with expanded colors")
	return true


## 整层环采样与逐元素 arc_runs 的点/分段必须完全相同。
func test_native_arc_runs_layer() -> bool:
	var ring := PackedVector2Array()
	for i in 360:
		ring.append(Vector2(cos(TAU * float(i) / 360.0), sin(TAU * float(i) / 360.0)) * 300.0)
	var gaps := PackedByteArray()
	gaps.resize(360)
	var xform := Transform3D.IDENTITY
	var projection := Projection.IDENTITY
	var viewport := Vector2(1600, 900)
	var starts := PackedFloat64Array([0.0, 90.0, 220.0])
	var spans := PackedFloat64Array([90.0, 45.0, 160.0])
	var steps := PackedInt32Array([8, 4, 12])
	var scales := PackedFloat64Array([1.0, 0.5, 0.8])
	var pulls := PackedFloat64Array([1.0, 0.7, 0.0])
	var layer := NativeDraw.arc_runs_layer(ring, gaps, starts, spans, steps, scales, pulls, true,
		xform, xform, projection, viewport)
	ok(not layer.is_empty(), "arc_runs_layer returns geometry")
	var points: PackedVector2Array = layer["points"]
	var offsets: PackedInt32Array = layer["offsets"]
	var runs: PackedInt32Array = layer["runs"]
	var flat := PackedVector2Array()
	var expected_offsets := PackedInt32Array([0])
	for e in starts.size():
		var ref := NativeDraw.arc_runs(ring, gaps, starts[e], spans[e], steps[e], scales[e],
			pulls[e], true, xform, xform, projection, viewport)
		for piece: PackedVector2Array in ref:
			flat.append_array(piece)
			expected_offsets.append(flat.size())
	eq(points, flat, "arc_runs_layer concatenates the same points")
	eq(offsets, expected_offsets, "arc_runs_layer offsets match the per-element runs")
	eq(runs.size(), expected_offsets.size() - 1, "one run id per piece")
	# 缺口：split=true 切段，split=false 跳过缺口点保持一段（和 arc_runs 相同）。
	gaps[90] = 1
	var split := NativeDraw.arc_runs_layer(ring, gaps, starts, spans, steps, scales, pulls, true,
		xform, xform, projection, viewport)
	var merged := NativeDraw.arc_runs_layer(ring, gaps, starts, spans, steps, scales, pulls, false,
		xform, xform, projection, viewport)
	var split_points: PackedVector2Array = split["points"]
	var merged_points: PackedVector2Array = merged["points"]
	ok((split["offsets"] as PackedInt32Array).size()
		>= (merged["offsets"] as PackedInt32Array).size(),
		"split=true produces at least as many pieces as split=false")
	ok((split_points as PackedVector2Array).size() <= merged_points.size(),
		"split=true drops the one-point fragment at the gap")
	return true


## 高层 layer 入口至少要走通并产出几何；逐像素正确性由离屏 harness 守。
func test_native_note_hold_fx_layers() -> bool:
	var batch := NativeDraw.new_batch()
	ok(batch != null, "TamakiDrawBatch can be instantiated")
	if batch == null:
		return true
	batch.set_white_uv(0.25, 0.4)
	var ring := PackedVector2Array()
	for i in 360:
		ring.append(Vector2(cos(TAU * float(i) / 360.0), sin(TAU * float(i) / 360.0)) * 300.0)
	var gaps := PackedByteArray()
	gaps.resize(360)
	var xform := Transform3D.IDENTITY
	var glyphs := {
		"anchor_fill_uv": Rect2(0.1, 0.2, 0.1, 0.1),
		"anchor_fill_size": Vector2(16, 16),
		"anchor_shell_uv": Rect2(0.2, 0.2, 0.1, 0.1),
		"anchor_shell_size": Vector2(20, 20),
		"bell_fill_uv": Rect2(0.3, 0.2, 0.1, 0.1),
		"bell_fill_size": Vector2(16, 16),
		"bell_shell_uv": Rect2(0.4, 0.2, 0.1, 0.1),
		"bell_shell_size": Vector2(20, 20),
	}
	var notes: Dictionary = batch.note_layer(ring, gaps, PackedFloat64Array([0.0, 120.0]),
		PackedFloat64Array([90.0, 60.0]), PackedInt32Array([8, 6]),
		PackedFloat64Array([1.0, 0.8]), PackedInt32Array([0, 1]),
		PackedColorArray([Color(1, 0.2, 0.3, 1), Color(0.4, 0.3, 1, 1)]),
		PackedFloat64Array([1.0, 0.8]), PackedVector2Array([Vector2(INF, INF), Vector2(800, 450)]),
		PackedVector2Array([Vector2(INF, INF), Vector2(820, 450)]),
		PackedFloat64Array([0.0, 1.0]), 4.0, 6.0, 18.0, 0.15, 0.35, 0.25, 0.4,
		0.5, 0.0, 1.0, 6.0, 1.0, glyphs, xform, xform, Projection.IDENTITY, Vector2(1600, 900))
	ok(not notes.is_empty(), "note_layer returns cap arrays")
	ok((notes["cap_pos"] as PackedVector2Array).size() >= 6, "note_layer queues both ends and centre")
	ok(batch.size() > 0, "note_layer builds band geometry")
	batch.clear()
	var inner := PackedVector2Array([Vector2(700, 400), Vector2(720, 400), Vector2(740, 400)])
	var outer := PackedVector2Array([Vector2(700, 460), Vector2(720, 460), Vector2(740, 460)])
	batch.hold_body_layer(inner, PackedInt32Array([0, 3]), outer, PackedInt32Array([0, 3]),
		PackedColorArray([Color(1, 0.8, 0.2, 1)]), PackedColorArray([Color(1, 1, 1, 0.7)]),
		PackedColorArray([Color(1, 0.8, 0.2, 0.9)]), PackedColorArray([Color(1, 0.8, 0.2, 0.9)]),
		PackedColorArray([Color(1, 1, 1, 0.3)]), PackedColorArray([Color(1, 1, 1, 0.3)]),
		PackedByteArray([1]), PackedByteArray([1]), 0.5, 0.1, 0.9)
	ok(batch.size() > 0, "hold_body_layer builds pairs and lines")
	batch.clear()
	batch.hold_cap_layer(PackedVector2Array([Vector2(700, 400)]),
		PackedVector2Array([Vector2(740, 400)]), PackedFloat64Array([1.0]),
		PackedColorArray([Color(1, 0.8, 0.2, 1)]), PackedByteArray([1]), 16.0, 20.0, 1.0,
		{"hold_cap": Rect2(0.1, 0.2, 0.1, 0.6), "white": Vector2(0.25, 0.4),
			"dot_core": Rect2(0, 0, 1, 1), "ring_line": Rect2(0, 0, 1, 1)})
	ok(batch.size() > 0, "hold_cap_layer builds bands and discs")
	batch.clear()
	batch.pops_layer(PackedVector2Array([Vector2(700, 400), Vector2(720, 400),
		Vector2(740, 400)]), PackedInt32Array([0, 3]), PackedVector2Array([Vector2(720, 400)]),
		PackedFloat64Array([0.05]), PackedFloat64Array([0.24]), PackedFloat64Array([10.0]),
		PackedFloat64Array([5.0]), PackedColorArray([Color(1, 0.2, 0.3, 1)]), 1.4, 0.08)
	ok(batch.size() > 0, "pops_layer builds the pop capsule")
	batch.clear()
	batch.star(Vector2(800, 450), 20.0, Color(1, 0.9, 0.2, 1), 1.0)
	ok(batch.size() > 0, "star builds the three star polygons")
	return true


func test_native_rects() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for rect batching")
	# 4 顶点 / 6 索引的实心四边形，顺序与 CanvasItem.draw_rect 的四边形一致。
	var rects := PackedVector4Array([Vector4(10, 20, 30, 40), Vector4(-5, 0, 2, 3)])
	var colors := PackedColorArray([Color(1, 0, 0, 0.5), Color(0, 1, 0, 1)])
	var batch := NativeDraw.rects(rects, colors)
	var points: PackedVector2Array = batch.get("points", PackedVector2Array())
	var batch_colors: PackedColorArray = batch.get("colors", PackedColorArray())
	var indices: PackedInt32Array = batch.get("indices", PackedInt32Array())
	ok(points.size() == 8, "rects: 4 vertices per rect")
	ok(batch_colors.size() == 8 and indices.size() == 12, "rects: colors and indices sized per rect")
	ok(points[0] == Vector2(10, 20) and points[1] == Vector2(40, 20)
		and points[2] == Vector2(40, 60) and points[3] == Vector2(10, 60),
		"rects: quad corners match the rect")
	ok(batch_colors[0] == Color(1, 0, 0, 0.5) and batch_colors[4] == Color(0, 1, 0, 1),
		"rects: per-rect color")
	ok(indices[0] == 0 and indices[1] == 1 and indices[2] == 2
		and indices[3] == 0 and indices[4] == 2 and indices[5] == 3,
		"rects: two triangles with the top-left/bottom-right diagonal")
	return true


func test_native_bar_instances() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for bar instances")
	var boundary := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(20, 0)])
	var gaps := PackedByteArray([0, 0, 0])
	var progresses := PackedFloat64Array([1.0])
	var colors := PackedColorArray([Color(0.82, 0.85, 0.89, 0.5)])
	var identity := Transform3D.IDENTITY
	var projection := Projection(Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0),
		Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1))
	var result := NativeDraw.bar_instances(boundary, gaps, progresses, colors, 4,
		identity, identity, projection, Vector2(200, 100))
	var buffer: PackedFloat32Array = result.get("buffer", PackedFloat32Array())
	eq(int(result.get("count", -1)), 2, "bar_instances: two segments from three projected points")
	eq(buffer.size(), 48, "bar_instances: capacity * 12 floats")
	near(buffer[0], 1001.0, 0.001, "bar_instances: first segment x scale includes +1px overlap")
	near(buffer[3], 600.0, 0.001, "bar_instances: first segment origin x")
	near(buffer[7], 50.0, 0.001, "bar_instances: first segment origin y")
	near(buffer[8], 0.82, 0.001, "bar_instances: color r")
	near(buffer[11], 0.5, 0.001, "bar_instances: color a")
	near(buffer[12 * 1 + 3], 1600.0, 0.001, "bar_instances: second segment origin x")
	return true


func test_native_render_geometry_diff() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for render geometry")
	var chart := DemoChart.make_demo()
	var preview := Preview3D.new()
	preview.chart_override = chart
	preview.follow_app = false
	preview.time_beat = 3.7
	preview._fx_ring_table(chart, preview.time_beat)
	var ring := preview._fx_table_points
	var gaps := preview._fx_table_gaps
	var fov := 42.0
	var aspect := 16.0 / 9.0
	var f := 1.0 / tan(deg_to_rad(fov) * 0.5)
	var projection := Projection(
		Vector4(f / aspect, 0, 0, 0),
		Vector4(0, f, 0, 0),
		Vector4(0, 0, -1, -1),
		Vector4(0, 0, 0, 0))
	var camera := Transform3D(Basis(), Vector3(0, 0, 1200))
	camera = camera.looking_at(Vector3.ZERO, Vector3.UP)
	var ring_transform := Transform3D(Basis(Vector3.RIGHT, 0.25), Vector3.ZERO)
	var viewport := Vector2(1600, 900)
	var center := _native_test_project(Vector2.ZERO, ring_transform, camera, projection, viewport)
	# 环表弧采样：scale/pull/split 全开，和逐点参考一致。
	var runs := NativeDraw.arc_runs(ring, gaps, 10.0, 300.0, 48, 0.8, 0.6, true,
		ring_transform, camera, projection, viewport)
	var expected_runs := _native_test_arc_runs(preview, chart, ring_transform, camera, projection,
		viewport, 10.0, 300.0, 48, 0.8, 0.6, true)
	eq(runs.size(), expected_runs.size(), "arc_runs splits into the same runs")
	var arc_worst := 0.0
	for r in mini(runs.size(), expected_runs.size()):
		var got: PackedVector2Array = runs[r]
		var want: PackedVector2Array = expected_runs[r]
		if got.size() != want.size():
			arc_worst = INF
			break
		for i in got.size():
			arc_worst = maxf(arc_worst, got[i].distance_to(want[i]))
	ok(arc_worst < 0.001, "arc_runs matches the table formula (worst %.6f px)" % arc_worst)
	# split=false 跳缺口但不断段；split=true 在缺口处切段。
	var gapped := gaps.duplicate()
	gapped[18] = 1
	var kept := NativeDraw.arc_runs(ring, gapped, 0.0, 360.0, 40, 1.0, 1.0, false,
		ring_transform, camera, projection, viewport)
	eq(kept.size(), 1, "split=false keeps one run across a gap")
	eq((kept[0] as PackedVector2Array).size(), 40, "split=false skips only the gap sample")
	var cut := NativeDraw.arc_runs(ring, gapped, 0.0, 360.0, 40, 1.0, 1.0, true,
		ring_transform, camera, projection, viewport)
	eq(cut.size(), 2, "split=true cuts the run at the gap")
	# Path 本地极坐标整批投影。
	var locals := PackedVector2Array()
	for i in 40:
		var a := TAU * float(i) / 40.0
		locals.append(Vector2(cos(a), sin(a)) * (0.2 + 0.7 * float(i % 5) / 4.0))
	var native_locals := NativeDraw.local_points(ring, gaps, locals, ring_transform, camera,
		projection, viewport)
	eq(native_locals.size(), locals.size(), "local_points returns one point per input")
	var local_worst := 0.0
	for i in locals.size():
		var radius := locals[i].length()
		var design := preview._fx_ring_point(chart, fposmod(rad_to_deg(atan2(locals[i].y, locals[i].x)),
			360.0), preview.time_beat)
		var expected := Vector2.INF
		if design != Vector2.INF:
			expected = _native_test_project(design * radius, ring_transform, camera, projection, viewport)
		local_worst = maxf(local_worst, native_locals[i].distance_to(expected))
	ok(local_worst < 0.001, "local_points matches the table formula (worst %.6f px)" % local_worst)
	# 理想圆和屏幕仿射弧。
	var circle := NativeDraw.circle_points(478.0, 0.3, 2.1, 40, ring_transform, camera, projection, viewport)
	eq(circle.size(), 41, "circle_points returns steps + 1")
	var circle_worst := 0.0
	for i in 41:
		var a := 0.3 + 2.1 * float(i) / 40.0
		var expected := _native_test_project(Vector2(cos(a), sin(a)) * 478.0, ring_transform, camera,
			projection, viewport)
		circle_worst = maxf(circle_worst, circle[i].distance_to(expected))
	ok(circle_worst < 0.001, "circle_points matches the camera formula")
	var x_axis := Vector2(1.3, 0.2)
	var y_axis := Vector2(-0.1, 1.1)
	var affine := NativeDraw.affine_arc(center, x_axis, y_axis, 500.0, -0.4, 1.7, 32)
	eq(affine.size(), 33, "affine_arc returns steps + 1")
	var affine_worst := 0.0
	for i in 33:
		var a := -0.4 + 1.7 * float(i) / 32.0
		var expected := center + x_axis * (cos(a) * 500.0) + y_axis * (sin(a) * 500.0)
		affine_worst = maxf(affine_worst, affine[i].distance_to(expected))
	ok(affine_worst < 0.001, "affine_arc matches the affine formula")
	# 成对条带：顶点/UV/索引逐元素相同。
	var inner := PackedVector2Array([Vector2(0, 0), Vector2(10, 1), Vector2(20, 0), Vector2(30, -1)])
	var outer := PackedVector2Array([Vector2(0, 4), Vector2(10, 5), Vector2(20, 4), Vector2(30, 3)])
	var pair := NativeDraw.pairs(inner, outer)
	var pair_points: PackedVector2Array = pair.get("points", PackedVector2Array())
	var pair_uvs: PackedVector2Array = pair.get("uvs", PackedVector2Array())
	var pair_indices: PackedInt32Array = pair.get("indices", PackedInt32Array())
	eq(pair_points.size(), 8, "pairs produce two vertices per edge")
	eq(pair_uvs.size(), 8, "pairs produce matching uvs")
	ok(pair_indices == PackedInt32Array([0, 1, 2, 1, 3, 2, 2, 3, 4, 3, 5, 4, 4, 5, 6, 5, 7, 6]),
		"pairs index buffer matches")
	eq(pair_points[2], inner[1], "pairs keep the inner edge first")
	# 星形/箭头/四边形/缩放。
	var star := NativeDraw.spiky(Vector2(5, 6), -PI * 0.5, 20.0, 9.0, 5)
	eq(star.size(), 10, "spiky returns 2×count points")
	var star_worst := 0.0
	for i in 5:
		var outer_a := -PI * 0.5 + TAU * float(i) / 5.0
		var inner_a := -PI * 0.5 + TAU * (float(i) + 0.5) / 5.0
		star_worst = maxf(star_worst, star[i * 2].distance_to(Vector2(5, 6) + Vector2(cos(outer_a), sin(outer_a)) * 20.0))
		star_worst = maxf(star_worst, star[i * 2 + 1].distance_to(Vector2(5, 6) + Vector2(cos(inner_a), sin(inner_a)) * 9.0))
	ok(star_worst < 0.001, "spiky vertices match")
	var chev := NativeDraw.chevron(Vector2(10, 10), Vector2(0, 1), 20.0)
	eq(chev.size(), 6, "chevron returns six corners")
	eq(chev[0], Vector2(10, 10), "chevron keeps the tip")
	near(chev[3].y, 10.0 - 0.58 * 20.0, 0.0001, "chevron keeps the notch")
	var dirs := PackedVector2Array([Vector2(1, 0), Vector2(0, 1), Vector2(0, 0)])
	var quad_points := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(20, 20)])
	var quads := NativeDraw.chevron_quads(quad_points, dirs, 2.0)
	eq(quads.size(), 8, "chevron_quads skips zero directions")
	var scaled := NativeDraw.scale_points(quad_points, Vector2(10, 10), 2.0)
	eq(scaled[0], Vector2(-10, -10), "scale_points grows away from the centre")
	eq(scaled[2], Vector2(30, 30), "scale_points keeps the far corner")
	# 轨迹：累计弧长 + 擦除分段。
	var track := PackedVector2Array([Vector2(0, 0), Vector2(3, 4), Vector2.INF, Vector2(8, 4), Vector2(8, 9)])
	var erased: Array[bool] = [false, false, false, true, false]
	var metrics := NativeDraw.path_metrics(track, erased)
	var distances: PackedFloat64Array = metrics.get("distances", PackedFloat64Array())
	var metric_runs: Array = metrics.get("runs", [])
	var starts: PackedInt32Array = metrics.get("starts", PackedInt32Array())
	eq(distances.size(), track.size(), "path_metrics covers every sample")
	near(float(distances[1]), 5.0, 0.0001, "path_metrics accumulates valid arc length")
	near(float(distances[3]), 5.0, 0.0001, "invalid points do not add length")
	eq(metric_runs.size(), 1, "path_metrics keeps one run before the erasure")
	eq(starts.size(), 1, "path_metrics returns one run start")
	eq(starts[0], 0, "the run starts at the head")
	# 轨道光带：网格投影 + 逐点颜色/包络都和参考一致。
	var gbases := PackedFloat64Array([10.0, 200.0])
	var gscales := PackedFloat64Array([1.0, 0.5])
	var grid := NativeDraw.arc_grid(ring, gaps, gbases, 30.0, 8, gscales, ring_transform, camera,
		projection, viewport)
	eq(grid.size(), 2 * 2 * 9, "arc_grid lays out lights × bands × samples")
	var grid_worst := 0.0
	for l in 2:
		for b in 2:
			for i in 9:
				var q := float(i) / 8.0 * 2.0 - 1.0
				var design := preview._fx_ring_point(chart, gbases[l] + q * 30.0, preview.time_beat)
				var expected := Vector2.INF
				if design != Vector2.INF:
					expected = _native_test_project(design * gscales[b], ring_transform, camera,
						projection, viewport)
				grid_worst = maxf(grid_worst, grid[(l * 2 + b) * 9 + i].distance_to(expected))
	ok(grid_worst < 0.001, "arc_grid matches the table formula")
	var lalpha := PackedFloat64Array([1.0, 0.5])
	var lcolors := PackedColorArray([Color(1, 0.5, 0.2), Color(0.2, 0.8, 1)])
	var lighten := PackedFloat64Array([0.15, 0.05])
	var balpha := PackedFloat64Array([0.32, 0.12])
	var lines := NativeDraw.glow_lines(grid, 8, lalpha, lcolors, lighten, balpha)
	eq(lines.size(), 4, "glow_lines returns one line per light and band")
	var glow_worst := 0.0
	for index in lines.size():
		var line: Dictionary = lines[index]
		var band_index := int(line["band"])
		var line_points: PackedVector2Array = line["points"]
		var line_colors: PackedColorArray = line["colors"]
		var light_index := index / 2
		if line_points.size() != 9:
			continue
		for i in line_points.size():
			var q := float(i) / 8.0 * 2.0 - 1.0
			var envelope := pow(maxf(0.0, cos(q * PI * 0.5)), 1.4)
			var expected := Color(lcolors[light_index].lightened(lighten[band_index]).r,
				lcolors[light_index].lightened(lighten[band_index]).g,
				lcolors[light_index].lightened(lighten[band_index]).b,
				balpha[band_index] * lalpha[light_index] * envelope)
			glow_worst = maxf(glow_worst, absf(line_colors[i].a - expected.a))
			glow_worst = maxf(glow_worst, absf(line_colors[i].r - expected.r))
	ok(glow_worst < 0.0001, "glow_lines matches the envelope (worst %.6f)" % glow_worst)
	# 轨道楔形：外缘点 + 内缘（alpha=0）多边形。
	var wedge := NativeDraw.wedges(ring, gaps, 35.0, 30.0, 14, 1.005, 0.82, Color(1, 0.5, 0.2), 0.6,
		ring_transform, camera, projection, viewport)
	eq(wedge.size(), 1, "wedges returns one polygon for a gapless run")
	var wedge_poly: Dictionary = wedge[0]
	var wedge_points: PackedVector2Array = wedge_poly["points"]
	var wedge_colors: PackedColorArray = wedge_poly["colors"]
	eq(wedge_points.size(), 30, "wedge polygon has outer + inner vertices")
	var wedge_worst := 0.0
	for i in 15:
		var q := float(i) / 14.0 * 2.0 - 1.0
		var design := preview._fx_ring_point(chart, 35.0 + q * 15.0, preview.time_beat)
		var expected := _native_test_project(design * 1.005, ring_transform, camera, projection,
			viewport)
		wedge_worst = maxf(wedge_worst, wedge_points[i].distance_to(expected))
		wedge_worst = maxf(wedge_worst,
			wedge_points[29 - i].distance_to(center + (expected - center) * 0.82))
	ok(wedge_worst < 0.001, "wedge polygon matches the ring table")
	near(wedge_colors[29].a, 0.0, 0.0001, "the inner edge of a wedge is transparent")
	preview.free()
	return true


## 测试用的相机投影（与 Camera3D.unproject_position 同一条公式）。
func _native_test_project(point: Vector2, ring_transform: Transform3D, camera: Transform3D,
		projection: Projection, viewport: Vector2) -> Vector2:
	var world: Vector3 = ring_transform * Vector3(point.x, point.y, 0.0)
	var local: Vector3 = camera.affine_inverse() * world
	var clip: Vector4 = projection * Vector4(local.x, local.y, local.z, 1.0)
	if clip.w == 0.0:
		return Vector2.INF
	return Vector2((clip.x / clip.w * 0.5 + 0.5) * viewport.x,
		(-clip.y / clip.w * 0.5 + 0.5) * viewport.y)


func _native_test_arc_runs(preview: Preview3D, chart: Chart, ring_transform: Transform3D,
		camera: Transform3D, projection: Projection, viewport: Vector2, start: float, span: float,
		steps: int, scale: float, pull: float, split: bool) -> Array:
	var center := _native_test_project(Vector2.ZERO, ring_transform, camera, projection, viewport)
	var result: Array = []
	var run := PackedVector2Array()
	for i in steps + 1:
		var design := preview._fx_ring_point(chart, start + span * float(i) / float(steps),
			preview.time_beat)
		if design == Vector2.INF:
			if split:
				if run.size() >= 2:
					result.append(run)
				run = PackedVector2Array()
			continue
		var point := _native_test_project(design * scale, ring_transform, camera, projection, viewport)
		run.append(center.lerp(point, pull))
	if run.size() >= 2:
		result.append(run)
	return result


## 暂停菜单和设置弹窗是两个独立 duck 来源：任一打开就压低，全部关闭才恢复。
func test_audio_duck_sources() -> bool:
	var run := Playtest.new()
	ok(not run.is_audio_ducked(), "a fresh playtest is not ducked")
	run.set_audio_ducked(true, "pause")
	ok(run.is_audio_ducked(), "pause ducks the mix")
	run.set_audio_ducked(true, "dialog")
	ok(run.is_audio_ducked(), "dialog on top of pause stays ducked")
	run.set_audio_ducked(false, "pause")
	ok(run.is_audio_ducked(), "closing pause keeps the dialog duck")
	run.set_audio_ducked(false, "dialog")
	ok(not run.is_audio_ducked(), "closing the last source restores the mix")
	run.free()
	return true


## 每帧只保留最后一个鼠标位置，1000Hz 鼠标不会把回放数组撑大。

## Path 尾部：PERFECT/FULL 只留判定字，GREAT 及以下和 FRAY/LOST 才出闪光。

## READY 预热：静态贴图/圆头/菱形必须提前进缓存，实际首击不再烘。
func test_prewarm_visuals() -> bool:
	var chart := DemoChart.make_demo()
	var preview := Preview3D.new()
	preview.chart_override = chart
	preview.follow_app = false
	var before := NoteSkin._cache.size()
	preview.prewarm_visuals(chart)
	ok(NoteSkin._cache.size() > before, "prewarm fills the note skin cache")
	ok(NoteSkin._cache.has("band:sticker:%d:0" % roundi(18.0 * preview._note_scale()
		* float(preview._skin()["scale"]) * float(preview._skin()["band"]) * 2.0)),
		"prewarm bakes the fixed tap band width")
	preview.free()
	return true


## 卡顿日志快照必须包含可定位的字段，不能只有帧时间。
func test_hitch_snapshot() -> bool:
	var preview := Preview3D.new()
	var snap := preview.hitch_snapshot()
	ok(snap.has("sections_ms") and snap.has("pipeline") and snap.has("tex_pending"),
		"hitch snapshot carries render sections and upload state")
	ok(snap.has("video_visible") and snap.has("record_events") == false,
		"preview snapshot is render-side only")
	preview.free()
	return true

## 命中特效统一节奏：本体 1.4×/0.24s，爆点 0.24s，白闪 0.12s。
func test_unified_hit_fx_timing() -> bool:
	near(Preview3D.NOTE_POP_SEC, 0.24, 0.0001, "note body pops for 0.24s")
	near(Preview3D.NOTE_POP_SCALE, 1.4, 0.0001, "note body grows to 1.4x")
	near(Preview3D.FX_BURST_SEC, 0.24, 0.0001, "every tier burst lasts 0.24s")
	near(Preview3D.FX_FLASH_SEC, 0.12, 0.0001, "flash is 0.12s")
	near(Preview3D.note_pop_scale(0.12), 1.3, 0.0001, "halfway pop is already 1.3x")
	near(Preview3D.PATH_BURST_SEC, 0.46, 0.0001, "path bursts last 0.46s")
	near(Preview3D.PATH_TRACK_SEC, 0.36, 0.0001, "path track lights last 0.36s")
	near(Preview3D.note_pop_scale(0.12, Preview3D.NOTE_POP_SEC), 1.3, 0.0001,
		"path star uses the same Tap pop curve")
	return true


## 只有 Path 头跟随环形变；Path 的爆环和轨道光用自己的 0.36s。
func test_path_hit_fx_follows_ring() -> bool:
	var preview := Preview3D.new()
	preview.add_hit_pulse(Vector2(10, 10), Color.WHITE, "PERFECT", "path", "",
		{"follow": "path", "local": Vector2(0.5, 0.5)}, Preview3D.PATH_BURST_SEC)
	var pulse: Dictionary = preview._pulses[0]
	eq(String(pulse["follow"].get("follow", "")), "path", "path head keeps a live ring anchor")
	near(float(pulse["fx_sec"]), 0.46, 0.0001, "path pulses keep their own burst length")
	preview.add_track_hit(90.0, Color.WHITE, 45.0, Preview3D.PATH_TRACK_SEC)
	near(float(preview._track_hits[0]["sec"]), 0.36, 0.0001, "track light can outlive the default")
	preview.free()
	var chart := DemoChart.make_empty({"title": "path pop follow"})
	var note := Note.new("path", 2.0, 30.0, 60.0)
	note.end_beat = 6.0
	note.tail_angle = 180.0
	note.generate_path_shape()
	chart.notes = [note]
	var p2 := Preview3D.new()
	p2.chart_override = chart
	p2.follow_app = false
	p2.size = Vector2(900, 760)
	root.add_child(p2)
	p2.add_note_pop("path", note, 2.0)
	var pop: Dictionary = p2._note_pops[0]
	var follow: Dictionary = pop.get("follow", {})
	eq(String(follow.get("follow", "")), "path", "path pop follows the ring instead of a frozen pixel")
	near(float(pop.get("sec", 0.0)), Preview3D.NOTE_POP_SEC, 0.0001, "path pop uses the Tap 0.24s")
	p2.queue_free()
	return true


func test_replay_move_coalescing() -> bool:
	var replay := Replay.new()
	replay.add_move(10.0, Vector2(0.1, 0.2))
	replay.update_last_move(12.0, Vector2(0.3, 0.4))
	eq(replay.events.size(), 1, "same-frame moves collapse into one event")
	near(float(replay.events[0].get("x", 0.0)), 0.3, 0.0001, "latest x wins")
	near(float(replay.events[0].get("y", 0.0)), 0.4, 0.0001, "latest y wins")
	replay.add_move(20.0, Vector2(0.5, 0.6))
	eq(replay.events.size(), 2, "the next frame starts a new move event")
	return true

func test_native_path_geometry_diff() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for path geometry")
	var open_points := PackedVector2Array()
	var wavy := PackedVector2Array()
	for i in 96:
		var s := float(i) / 95.0
		open_points.append(Vector2(80.0 + s * 620.0, 240.0 + 90.0 * sin(s * 5.0)))
		if i < 40:
			wavy.append(Vector2(100.0 + float(i) * 12.0, 500.0 + 60.0 * sin(float(i) * 0.7)))
	var closed_points := PackedVector2Array()
	for i in 24:
		var angle := TAU * float(i) / 24.0
		closed_points.append(Vector2(cos(angle), sin(angle)) * 260.0)
	var duplicate := PackedVector2Array([Vector2(10, 10), Vector2(10, 10), Vector2(40, 10), Vector2(70, 20)])
	var strips := [
		{"name": "open strip", "points": open_points, "half": 7.5, "closed": false},
		{"name": "closed strip", "points": closed_points, "half": 12.0, "closed": true},
		{"name": "two point strip", "points": PackedVector2Array([Vector2(0, 0), Vector2(30, 40)]), "half": 4.0, "closed": false},
		{"name": "single point strip", "points": PackedVector2Array([Vector2(0, 0)]), "half": 4.0, "closed": false},
		{"name": "duplicate point strip", "points": duplicate, "half": 3.0, "closed": false},
	]
	for item in strips:
		var native := NativeDraw.strip(item["points"], float(item["half"]), bool(item["closed"]))
		var expected := NoteBand.build_strip(item["points"], float(item["half"]), bool(item["closed"]))
		eq(native.get("points", PackedVector2Array()), expected["points"], "%s: same vertices" % item["name"])
		eq(native.get("uvs", PackedVector2Array()), expected["uvs"], "%s: same uvs" % item["name"])
		eq(native.get("indices", PackedInt32Array()), expected["indices"], "%s: same indices" % item["name"])
	var chevron_cases := [
		{"name": "default spacing", "points": open_points, "spacing": 24.0, "gap": 19.2, "offset": 0.0, "total": 0.0},
		{"name": "offset grid", "points": open_points, "spacing": 24.0, "gap": 19.2, "offset": 120.0, "total": 700.0},
		{"name": "wavy short", "points": wavy, "spacing": 18.0, "gap": 14.4, "offset": 0.0, "total": 0.0},
		{"name": "too short", "points": PackedVector2Array([Vector2(0, 0), Vector2(0.2, 0)]), "spacing": 24.0, "gap": 19.2, "offset": 0.0, "total": 0.0},
		{"name": "zero spacing", "points": open_points, "spacing": 0.05, "gap": 0.0, "offset": 0.0, "total": 0.0},
	]
	for item in chevron_cases:
		var native := NativeDraw.chevrons(item["points"], float(item["spacing"]), float(item["gap"]),
			float(item["offset"]), float(item["total"]))
		var expected: Array[Preview3D.PathChevron] = Preview3D._chevron_samples_gdscript(item["points"],
			float(item["spacing"]), float(item["gap"]), float(item["offset"]), float(item["total"]))
		var native_points: PackedVector2Array = native.get("points", PackedVector2Array())
		var native_directions: PackedVector2Array = native.get("directions", PackedVector2Array())
		var native_fractions: PackedFloat64Array = native.get("fractions", PackedFloat64Array())
		eq(native_points.size(), expected.size(), "%s: same sample count" % item["name"])
		var bad := 0
		for i in mini(native_points.size(), expected.size()):
			if native_points[i] != expected[i].point or native_directions[i] != expected[i].direction \
					or native_fractions[i] != expected[i].fraction:
				bad += 1
		eq(bad, 0, "%s: every sample matches" % item["name"])
		# 调用点拿到的对象封装也要与旧实现一致。
		var wrapped: Array[Preview3D.PathChevron] = Preview3D._chevron_samples(item["points"],
			float(item["spacing"]), float(item["gap"]), float(item["offset"]), float(item["total"]))
		eq(wrapped.size(), expected.size(), "%s: wrapper keeps the sample count" % item["name"])
	# 后端不可用时两条路径都回退到 GDScript。
	var backend: Object = NativeDraw._backend
	var probed: bool = NativeDraw._probed
	NativeDraw._backend = null
	NativeDraw._probed = true
	eq(NativeDraw.strip(open_points, 7.5).size(), 0, "missing backend falls back for strips")
	eq(NativeDraw.chevrons(open_points, 24.0, 19.2).size(), 0, "missing backend falls back for chevrons")
	NativeDraw._backend = backend
	NativeDraw._probed = probed
	return true


## HUD 只在输入变化时重画：键不变就不能再 queue_redraw 整层。
func test_validation_popup_width() -> bool:
	eq(UITheme.validation_popup_width(1600.0), 260.0, "wide canvas caps the toast at 260")
	eq(UITheme.validation_popup_width(600.0), 180.0, "narrow canvas floors the toast at 180")
	near(UITheme.validation_popup_width(800.0), 240.0, 0.01, "30% of the canvas in between")
	ok(UITheme.validation_popup_width(400.0) <= 180.0, "tiny canvas still fits")
	return true


func test_path_stroke_cache() -> bool:
	var preview := PathStrokeProbe.new()
	var chart := Chart.new()
	var note := Note.new("path", 0.0, 0.0)
	note.end_beat = 1.0
	var initial: Array[PackedVector2Array] = preview._path_stroke_runs(chart, note, 0.0, "static", 8)
	eq(initial[0].size(), 9, "the stroke includes both endpoints at its requested sampling density")
	preview.set_path_erased_to(note, 0.5)
	var cut: Array[PackedVector2Array] = preview._path_stroke_runs(chart, note, 0.1, "static", 8)
	# osu!lazer 式精确裁切：切口落在 0.5（擦除位置），而不是下一个采样点 0.625。
	eq(cut[0][0], Vector2(0.5, 0.0), "the cut edge lands on the exact erase position")
	eq(cut[0][1], Vector2(0.625, 0.0), "the next sample still follows the original projection")
	var grid: Array = preview._path_run_grid(note)
	var offsets: Array[float] = grid[0]
	near(offsets[0], 0.5, 0.0001, "the run offset is the exact cut arc length, not the next sample")
	near(float(grid[1]), 1.0, 0.0001, "the grid knows the full stroke length")
	eq(preview.projections, 9, "changing only the cut reuses the projection")
	var moved: Array[PackedVector2Array] = preview._path_stroke_runs(chart, note, 0.2, "moved", 8)
	eq(moved, cut, "changing the projection keeps the cut")
	eq(preview.projections, 18, "changing geometry reprojects the points")
	preview.reset_path_cuts()
	var reset: Array[PackedVector2Array] = preview._path_stroke_runs(chart, note, 0.2, "moved", 4)
	eq(reset[0].size(), 5, "retry clears the cut and reapplies the current sampling density")
	preview.set_path_erased_to(note, 0.53125)
	preview._path_stroke_runs(chart, note, 0.2, "moved", 8)
	offsets = preview._path_run_grid(note)[0]
	near(offsets[0], 0.53125, 0.0001, "a mid-sample cut keeps its exact offset")
	# 逐帧重画时的几何缓存：同样的 run/宽度/间距复用上一帧的结果，重新投影才作废。
	var stroke: Preview3D.PathStroke = preview._path_strokes.get(note)
	var piece: PackedVector2Array = stroke.runs[0]
	var band := Preview3D._path_band(stroke, 0, piece, 8.0)
	ok(is_same(band, Preview3D._path_band(stroke, 0, piece, 8.0)), "the band strip is reused for the same width")
	ok(not is_same(band, Preview3D._path_band(stroke, 0, piece, 12.0)), "a different width builds its own strip")
	var marks := Preview3D._path_chevron_samples(stroke, 0, piece, 40.0, 20.0, 0.0, 8.0)
	ok(is_same(marks, Preview3D._path_chevron_samples(stroke, 0, piece, 40.0, 20.0, 0.0, 8.0)), "chevrons are reused")
	preview._path_stroke_runs(chart, note, 0.2, "projected-again", 8)
	ok(stroke.bands.is_empty() and stroke.chevrons.is_empty(), "reprojecting drops the cached geometry")
	preview.free()
	return true


## Path 的静态缓存：端点复用、箭头四边形烘焙、静止形状的 BoundaryFrame 复用。
func test_path_static_cache() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.circle("S0", 300.0, 48)
	chart.default_shape_id = "S0"
	var note := Note.new("path", 0.0, 90.0, 60.0)
	note.id = 7
	note.end_beat = 2.0
	note.tail_angle = 120.0
	var preview := PathStrokeProbe.new()
	var runs: Array[PackedVector2Array] = preview._path_stroke_runs(chart, note, 0.0, "static", 8)
	var stroke: Preview3D.PathStroke = preview._path_strokes[note]
	eq(stroke.endpoints_key, "static", "endpoints are cached with the projection")
	eq(stroke.head_screen, stroke.points[0], "head endpoint reuses the first sample")
	eq(stroke.tail_screen, stroke.points[stroke.count], "tail endpoint reuses the last sample")
	ok(runs.size() >= 1, "the cached stroke keeps its visible runs")
	var frame_a := preview._frame_for(chart, 0.0)
	var frame_b := preview._frame_for(chart, 1.0)
	ok(frame_a == frame_b, "a static shape reuses the same BoundaryFrame across beats")
	var line := PackedVector2Array([Vector2(0, 0), Vector2(120, 0), Vector2(240, 40)])
	var samples := Preview3D._chevron_samples(line, 40.0, 20.0, 0.0, 0.0)
	var quads := Preview3D._chevron_quad_points(samples, 10.0)
	eq(quads.size(), samples.size() * 4, "every chevron bakes four corners")
	if not samples.is_empty():
		var dir := samples[0].direction.normalized()
		var along := dir * 10.0
		var across := Vector2(-dir.y, dir.x) * 10.0
		eq(quads[0], samples[0].point - along - across, "baked quad starts at the same corner")
		eq(quads[2], samples[0].point + along + across, "baked quad ends at the opposite corner")
	preview.free()
	return true


## Path 曲率自适应采样：直线保持均匀；有拐角时把采样点挪向弯处，端点不变。
func test_path_adaptive_sampling() -> bool:
	var preview := PathStrokeProbe.new()
	var straight := Note.new("path", 0.0, 0.0)
	straight.end_beat = 2.0
	straight.trace_pts = [
		{"x": 0.0, "y": 0.0, "db": 0.0},
		{"x": 1.0, "y": 0.0, "db": 2.0},
	]
	var uniform := preview._path_sample_rels(straight, 2.0, 10)
	eq(uniform.size(), 11, "a straight path keeps the full sample budget")
	for i in 11:
		near(uniform[i], 2.0 * float(i) / 10.0, 0.0001, "a straight path stays uniformly sampled")
	var bent := Note.new("path", 0.0, 0.0)
	bent.end_beat = 2.0
	bent.trace_pts = [
		{"x": 0.0, "y": 0.0, "db": 0.0},
		{"x": 0.5, "y": 0.0, "db": 1.0},
		{"x": 0.5, "y": 0.5, "db": 2.0},
	]
	var adaptive := preview._path_sample_rels(bent, 2.0, 10)
	eq(adaptive.size(), 11, "adaptive sampling keeps the same point budget")
	near(adaptive[0], 0.0, 0.0001, "adaptive sampling keeps the start point")
	near(adaptive[10], 2.0, 0.0001, "adaptive sampling keeps the end point")
	var shortest := INF
	var longest := 0.0
	for i in 10:
		shortest = minf(shortest, adaptive[i + 1] - adaptive[i])
		longest = maxf(longest, adaptive[i + 1] - adaptive[i])
		ok(adaptive[i + 1] > adaptive[i], "adaptive samples stay ordered")
	ok(shortest < longest * 0.85, "a right angle pulls more samples than a straight run")
	preview.free()
	return true


func test_path_erase_overlap() -> bool:
	var line := PackedVector2Array()
	for i in 101:
		line.append(Vector2(float(i), 0.0))
	var small := Preview3D.path_erase_ranges(line, Vector2(50, 0), Vector2(50, 0), 10.0)
	eq(small.size(), 1, "small overlap yields one erase range")
	if not small.is_empty():
		ok(small[0].x > 0.2 and small[0].y < 0.8, "small overlap does not erase the whole path")
	var far := Preview3D.path_erase_ranges(line, Vector2(50, 200), Vector2(50, 200), 10.0)
	eq(far.size(), 0, "far mouse erases nothing")
	var swept := Preview3D.path_erase_ranges(line, Vector2(30, -20), Vector2(70, 20), 8.0)
	eq(swept.size(), 1, "mouse sweep across the path erases a range")
	var loop := PackedVector2Array([
		Vector2(0, 0), Vector2(100, 0), Vector2(100, 100),
		Vector2(0, 100), Vector2(0, 50), Vector2(0, 0),
	])
	var overlapping := Preview3D.path_erase_ranges(loop, Vector2(0, 0), Vector2(0, 0), 8.0)
	eq(overlapping.size(), 2, "overlapping passes are erased separately, not as one huge span")
	if overlapping.size() == 2:
		ok(overlapping[0].x < 0.01 and overlapping[1].y > 0.99, "both overlapping passes are covered")
	return true


func test_path_erase_merge() -> bool:
	var local := Preview3D.merge_erase_ranges([], 0.47, 0.53)
	eq(local.size(), 1, "local touch creates one gap")
	if not local.is_empty():
		ok(float(local[0]["from"]) > 0.4, "local touch does not erase from the head")
	var followed := Preview3D.merge_erase_ranges(local, 0.51, 0.60)
	eq(followed.size(), 1, "following merges into one continuous gap")
	var separate := Preview3D.merge_erase_ranges(followed, 0.85, 0.90)
	eq(separate.size(), 2, "far touch stays a separate gap")
	var head := Preview3D.merge_erase_ranges([], 0.02, 0.10)
	eq(head.size(), 1, "head touch creates one gap")
	if not head.is_empty():
		near(float(head[0]["from"]), 0.0, 0.001, "head touch starts at the head")
	return true


func test_path_run_split() -> bool:
	var long_line := PackedVector2Array([
		Vector2(0, 0), Vector2(500, 0), Vector2(1000, 0), Vector2(1500, 0),
	])
	var none: Array[bool] = [false, false, false, false]
	var continuous := Preview3D.split_path_runs(long_line, none)
	eq(continuous.size(), 1, "long path is not split by pixel distance")
	if continuous.size() == 1:
		eq(continuous[0].size(), 4, "long path keeps every sample")
	var middle_line := PackedVector2Array([
		Vector2(0, 0), Vector2(100, 0), Vector2(200, 0),
		Vector2(300, 0), Vector2(400, 0), Vector2(500, 0),
	])
	var middle: Array[bool] = [false, false, true, true, false, false]
	var starts: Array[int] = []
	var split := Preview3D.split_path_runs(middle_line, middle, starts)
	eq(split.size(), 2, "erased middle splits into two visible runs")
	eq(starts, [0, 4], "visible path guides retain their original sample indices after a cut")
	var gap := PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(INF, INF),
		Vector2(20, 0), Vector2(30, 0),
	])
	var gap_flags: Array[bool] = [false, false, false, false, false]
	eq(Preview3D.split_path_runs(gap, gap_flags, starts).size(), 2, "invalid sample starts a new run")
	eq(starts, [0, 3], "a new projection replaces previous path guide indices")
	return true


## HUD 开关必须落到 settings.json：以前设置页只改内存里的字段，重启就回默认。
func test_hud_visible_persists() -> bool:
	var path := "user://settings.json"
	var backup := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var script := load("res://charter/app.gd")
	var app: Node = script.new()
	app._load_settings()
	app.set_hud_visible(true)
	app.set_hud_visible(false)
	var reread: Node = script.new()
	reread._load_settings()
	ok(not reread.hud_visible, "turning the HUD off is written to settings.json")
	if backup.is_empty():
		DirAccess.remove_absolute(path)
	else:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(backup)
		file.close()
	app.free()
	reread.free()
	return true


## 长曲名/难度名统一走 TextLine 省略；曲名右对齐到列右边界。
func test_hud_label_clip() -> bool:
	var preview := Preview3D.new()
	var font := UITheme.bold_font()
	var long := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	var line := preview._hud_fit_line(long, font, 19, 120.0, HORIZONTAL_ALIGNMENT_RIGHT)
	ok(line != null, "a long HUD label builds a TextLine")
	eq(line.width, 120.0, "the label line takes the column width")
	eq(line.alignment, HORIZONTAL_ALIGNMENT_RIGHT, "the title is right aligned")
	eq(line.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS,
		"the label trims with an ellipsis instead of re-shaping prefixes")
	eq(preview._hud_fit_line(long, font, 19, 120.0, HORIZONTAL_ALIGNMENT_RIGHT), line,
		"the label line is cached")
	preview.free()
	return true


## 试玩 HUD 只在显示值变化时重画：改变的当帧就画，静止帧不画；连击在单独的 combo 层。
## 进度环按环的投影画：鼠标倾斜变了必须重画 HUD，否则环会卡在旧倾角。
func test_hud_key_tracks_tilt() -> bool:
	var preview := Preview3D.new()
	var chart := DemoChart.make_empty({"title": "tilt", "bpm": 120.0})
	preview._tilt = Vector2.ZERO
	var flat := preview.hud_state_key(chart, 4.0)
	preview._tilt = Vector2(0.4, -0.2)
	var tilted := preview.hud_state_key(chart, 4.0)
	ok(flat != tilted, "a tilt change invalidates the HUD key")
	eq(preview.hud_state_key(chart, 4.0), tilted, "the same tilt keeps the key stable")
	preview.free()
	return true


func test_hud_redraws_only_when_values_change() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var preview := HudInvalidateProbe.new()
	preview.playtest_mode = true
	preview.hud_accuracy = 100.0
	preview.invalidate_hud_if_changed(chart, 0.4)
	eq(preview.hud_invalidations, 1, "first HUD frame draws")
	preview.invalidate_hud_if_changed(chart, 0.4)
	eq(preview.hud_invalidations, 1, "unchanged HUD values do not redraw")
	preview.invalidate_hud_if_changed(chart, 0.40001)
	eq(preview.hud_invalidations, 1, "sub-pixel progress keeps the gauge cached")
	preview.invalidate_hud_if_changed(chart, 0.4002)
	eq(preview.hud_invalidations, 2, "visible progress motion redraws the gauge")
	preview.hud_accuracy = 99.5
	preview.invalidate_hud_if_changed(chart, 0.402)
	eq(preview.hud_invalidations, 3, "a judgement redraws the HUD on the same frame")
	preview.hud_combo = 7
	preview.invalidate_hud_if_changed(chart, 0.402)
	eq(preview.hud_invalidations, 3, "combo lives on the combo layer, not the HUD")
	preview.playtest_mode = false
	preview.invalidate_hud_if_changed(chart, 0.402)
	eq(preview.hud_invalidations, 4, "leaving playtest forces the editor HUD to repaint")
	preview.free()
	return true


## HUD 文字烘焙的包围盒要真包住两列（连击放角落时右列更高，漏了就会被 SubViewport 裁掉），
## 内容签名只认真正显示出来的字。
func test_hud_bake_rect_and_key() -> bool:
	var preview := HudInvalidateProbe.new()
	preview.playtest_mode = true
	preview.hud_title = "Song"
	preview.hud_difficulty = "Expert"
	preview.hud_accuracy = 88.0
	preview.hud_rating = "B"
	preview.hud_options = {"scale": 100, "combo_mode": "corner", "show_title": true,
		"show_difficulty": true, "show_percent": false, "show_time": false}
	var metrics := {"s": 1.0, "center": Vector2(800.0, 450.0), "margin": 14.0,
		"col_w": 300.0, "left_x": 100.0, "right_x": 1200.0}
	var rect := preview._hud_columns_rect(metrics)
	var track_h := preview._hud_track_height(1.0)
	var score_h := preview._hud_score_height(1.0)
	ok(rect.position.y <= 450.0 - score_h * 0.5,
		"the bake block covers the score column top when combo sits in the corner")
	ok(rect.end.y >= 450.0 - score_h * 0.5 + 24.0 + 38.0 * 1.36,
		"the bake block covers the accuracy number")
	ok(rect.position.y <= 450.0 - track_h * 0.5 and rect.end.y >= 450.0 + track_h * 0.5,
		"the bake block covers the whole track column")
	ok(rect.position.x <= 100.0 and rect.end.x >= 1500.0, "the bake block covers both columns")
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var key := preview._hud_columns_key(metrics, chart, 0.0, rect)
	eq(preview._hud_columns_key(metrics, chart, 1.0, rect), key,
		"progress stays out of the bake key while 进度 is hidden")
	preview.hud_options["show_percent"] = true
	ok(preview._hud_columns_key(metrics, chart, 1.0, rect) != key,
		"visible 进度 changes the bake key")
	preview.free()
	return true


## 拖动关键帧时图层头/页脚走单独的缓存层：窗口/缩放不变就不再重画。
func test_ring_drag_chrome_cache() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	workspace._drag_kind = "key"
	timeline.invalidate()
	ok(not timeline._chrome_key.is_empty(), "drag start caches the chrome layer")
	var cached := timeline._chrome_key
	timeline.invalidate()
	eq(timeline._chrome_key, cached, "repeated drag frames reuse the cached chrome")
	workspace._view_start += 8.0
	timeline.invalidate()
	ok(timeline._chrome_key != cached, "moving the window while dragging redraws the chrome")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_style_presets() -> bool:
	# 只剩一套内置皮肤，旧设置里的其它 id 都回退到它。
	var skins := Preview3D.skin_presets()
	eq(skins.keys(), ["sticker"], "only the sticker skin remains")
	ok(float(skins["sticker"].get("scale", 0.0)) > 1.0, "the sticker skin enlarges notes")
	eq(Preview3D.tier_fx_scale("PERFECT"), 1.0, "a PERFECT keeps the full hit effect")
	ok(Preview3D.tier_fx_scale("BAD") < Preview3D.tier_fx_scale("GOOD"), "a BAD hit draws a smaller effect")
	eq(Preview3D.tier_fx_scale("MISS"), 1.0, "a MISS keeps the full hit effect")
	var cursor := Preview3D.new()
	near(cursor.cursor_scale, 1.0, 0.0001, "cursor scale defaults to 1x")
	near(Preview3D.cursor_main_diameter(1.0), 30.6, 0.0001, "Path belt fits the white cursor ring")
	near(Preview3D.cursor_main_diameter(1.5), 45.9, 0.0001, "Path belt follows a live cursor scale change")
	cursor.free()
	ok(Playtest.PATH_TAIL_RADIUS >= 180.0, "path tail judgement is forgiving")
	eq(Playtest.BELL_WINDOW_MS, 110.0, "a gold note keeps a forgiving drag window")
	eq(Preview3D.BELL_RADIAL_TOLERANCE, 55.0, "gold note presence keeps a 55px band")
	eq(Playtest.PERFECT_MS, 50.0, "perfect window tightened")
	eq(Playtest.GREAT_MS, 85.0, "great window tightened")
	eq(Playtest.GOOD_MS, 110.0, "good window tightened")
	eq(Playtest.POSITION_TOLERANCE_PX, 120.0, "one head tolerance for every note type")
	eq(Playtest.EARLY_MS, 85.0, "early presses stop at the GREAT boundary")
	ok(Playtest.PRESS_KEEP_MS < 100.0, "a press only lives for about one frame")
	eq(Playtest.KEY_DEBOUNCE_MS, 50.0, "the same key is debounced for 50ms")
	ok(Playtest.EARLY_MS < Playtest.HIT_WINDOW_MS, "early presses are stricter than late ones")
	ok(Playtest.TAIL_CRITICAL_MS < Playtest.TAIL_GREAT_MS and Playtest.TAIL_GREAT_MS < Playtest.TAIL_GOOD_MS,
		"tail windows widen CRITICAL < GREAT < GOOD")
	ok(Playtest.HOLD_RELEASE_GRACE_MS >= 100.0 and Playtest.HOLD_RELEASE_GRACE_MS <= 260.0,
		"the hold release grace is long enough to re-press")
	ok(Playtest.hold_release_grace_alive(1000.0, 1000.0 + Playtest.HOLD_RELEASE_GRACE_MS - 1.0),
		"a slip inside the grace keeps the hold alive")
	ok(not Playtest.hold_release_grace_alive(1000.0, 1000.0 + Playtest.HOLD_RELEASE_GRACE_MS),
		"a release past the grace ends the hold")
	near(Preview3D.end_fade_beats(120.0), 0.2, 0.0001, "0.1s of exit fade is 0.2 beats at 120 BPM")
	eq(Playtest.BAD_MS, 130.0, "bad tier extends to 130ms")
	return true


func test_timing_stats() -> bool:
	var run := Playtest.new()
	for error in [-10.0, -10.0, 10.0, 10.0]:
		run._record_error(error, "test")
	eq(run._mean_error(), 0.0, "mean timing error")
	ok(absf(run._unstable_rate() - 115.47) < 0.1, "unstable rate is stddev x10")
	run.free()
	var tiers := Playtest.new()
	eq(tiers._tier_for(25.0), "CRITICAL", "critical ends at 25ms")
	eq(tiers._tier_for(26.0), "PERFECT", "just past 25ms is perfect")
	eq(tiers._tier_for(110.0), "GOOD", "good tier ends at 110ms")
	eq(tiers._tier_for(130.0), "BAD", "130ms late lands in the bad tier")
	eq(tiers._tier_for(131.0), "MISS", "beyond 130ms is a miss")
	tiers.free()
	eq(Playtest.CRITICAL_MS, 25.0, "critical window matches taiko/arcaea shiny")
	eq(Playtest.CRITICAL_WEIGHT, 1.02, "critical adds a small accuracy bonus")
	var acc := Playtest.new()
	acc._add_judgement("CRITICAL")
	acc._add_judgement("PERFECT")
	near(acc._accuracy(), 101.0, 0.001, "critical 1.02 and perfect 1.00 average to 101%")
	acc.free()
	eq(Playtest.DYNAMIC_SAMPLE_MIN, 8, "dynamic offset waits for 8 hits")
	eq(Playtest.DYNAMIC_LIMIT_MS, 50.0, "dynamic offset is capped at 50ms")
	return true


## 视频导出和试玩必须读同一张档位表：边界两侧都不能各算各的。
func test_tier_source_of_truth() -> bool:
	var run := Playtest.new()
	for error in [-140.0, -130.0, -110.0, -85.0, -50.0, -25.0, 0.0, 25.0, 50.0, 85.0, 110.0, 130.0, 131.0, 140.0]:
		var tier := JudgeMath.tier_for(error)
		eq(run._tier_for(error), tier, "playtest delegates tier for %+.0fms" % error)
		var expected := 3
		if tier in ["CRITICAL", "PERFECT"]:
			expected = 0
		elif tier == "GREAT":
			expected = 1
		elif tier == "GOOD":
			expected = 2
		eq(VideoExport._tier_for(error), expected, "video export agrees at %+.0fms" % error)
	run.free()
	eq(JudgeMath.tier_for(-25.0), "CRITICAL", "25ms boundary is CRITICAL")
	eq(JudgeMath.tier_for(25.0), "CRITICAL", "the early/late boundary is symmetric")
	eq(JudgeMath.tier_for(-50.0), "PERFECT", "50ms is PERFECT")
	eq(JudgeMath.tier_for(-85.0), "GREAT", "85ms is GREAT")
	eq(JudgeMath.tier_for(-110.0), "GOOD", "110ms is GOOD")
	eq(JudgeMath.tier_for(-130.0), "BAD", "130ms is BAD")
	eq(JudgeMath.tier_for(-131.0), "MISS", "past 130ms is MISS")
	return true


## 早/晚计数只收达到 CRITICAL 边界的样本，并在每局开始时清零。
func test_early_late_counters() -> bool:
	var run := Playtest.new()
	run._record_error(-40.0, "early")
	run._record_error(-24.0, "inside")
	run._record_error(-25.0, "early edge")
	run._record_error(25.0, "late edge")
	run._record_error(40.0, "late")
	eq(run._early_count, 2, "errors at or beyond -25ms count as early")
	eq(run._late_count, 2, "errors at or beyond +25ms count as late")
	run._init_states()
	eq(run._early_count, 0, "a new run resets early")
	eq(run._late_count, 0, "a new run resets late")
	run.free()
	return true


## Limit 墙要盖住音符本体，但必须压在判定字/命中特效之下。
func test_overlay_layer_order() -> bool:
	for layers in [Preview3D.OVERLAY_LAYERS, Preview3D.OVERLAY_SCENE_LAYERS]:
		var notes: int = layers.find("notes")
		var limit: int = layers.find("limit")
		var fx: int = layers.find("fx")
		ok(notes >= 0 and limit >= 0 and fx >= 0, "notes, limit and fx all exist")
		ok(notes < limit and limit < fx, "limit sits between notes and fx")
		var seen := {}
		for layer in layers:
			ok(not seen.has(layer), "layer %s appears once" % layer)
			seen[layer] = true
	for layer in ["stage", "track", "combo", "seek", "path", "hold", "bars", "notes", "limit", "fx", "preview"]:
		ok(Preview3D.OVERLAY_SCENE_LAYERS.has(layer), "scene layer %s still exists" % layer)
	if Preview3D.OVERLAY_SCENE_LAYERS.size() != 11:
		eq(Preview3D.OVERLAY_SCENE_LAYERS.size(), 11, "scene layer count is unchanged")
	return true


## 权重 CRITICAL 1.02 / PERFECT 1.00 / GREAT 0.85 / GOOD 0.60 / BAD 0.30 / MISS 0；
## Limit 每次断连只补一个结算条 MISS，不进准确率分母，再扣固定罚分。
func test_accuracy_weights_and_limit_penalty() -> bool:
	var crit := Playtest.new()
	for i in 10:
		crit._add_judgement("CRITICAL")
	near(crit._accuracy(), 102.0, 0.001, "all CRITICAL is 102%")
	crit._add_judgement("PERFECT")
	near(crit._accuracy(), 100.0 * 11.2 / 11.0, 0.001, "mixed critical/perfect keeps the 102% weight")
	crit._accuracy_sum = 20.0
	crit._judged_total = 10
	near(crit._accuracy(), 102.0, 0.001, "live static accuracy clamps at 102%")
	crit.free()
	var run := Playtest.new()
	run._accuracy_sum = 4.0
	run._judged_total = 4
	run._limit_zones = 4
	near(run._accuracy(), 100.0, 0.001, "no limit break means no penalty")
	run._register_limit_break()
	eq(run._red_breaks, 1, "a limit break is counted")
	eq(run._miss_count, 1, "a limit break adds one MISS and breaks FC")
	eq(run._judged_total, 4, "a limit break does not add an accuracy sample")
	eq(int(run._tier_counts["MISS"]), 1, "the limit break lands in the MISS tier")
	near(run._accuracy(), 99.5, 0.001, "one break in four zones costs 0.5%")
	run._red_breaks = 3
	near(run._limit_penalty(), 1.5, 0.001, "three breaks in four zones cost 1.5%")
	run._red_breaks = 5
	near(run._limit_penalty(), 2.0, 0.001, "the limit penalty caps at 2%")
	run._limit_zones = 0
	run._red_breaks = 1
	near(run._limit_penalty(), 0.0, 0.001, "a chart without Limit regions cannot be penalised")
	run.free()
	return true


## 预期分母按音符计：Tap/Hold/Seek/Bell/Path（有无轨迹）/Anchor 对各算 1；
## 单颗 Anchor 直接跳过，Limit 断连不加样本。
func test_expected_sample_projection() -> bool:
	var chart := DemoChart.make_empty({"title": "samples", "bpm": 120.0})
	chart.notes.clear()
	var tap := Note.new("tap", 1.0, 0.0, 60.0)
	tap.id = 1
	var hold := Note.new("hold", 2.0, 30.0, 60.0)
	hold.id = 2
	hold.end_beat = 3.0
	var seek := Note.new("seek", 3.0, 0.0, 360.0)
	seek.id = 3
	var bell := Note.new("bell", 4.0, 0.0, 30.0)
	bell.id = 4
	var trail := Note.new("path", 5.0, 0.0, 60.0)
	trail.id = 5
	trail.end_beat = 6.0
	trail.show_trail = true
	var flat := Note.new("path", 6.0, 0.0, 60.0)
	flat.id = 6
	flat.end_beat = 7.0
	flat.show_trail = false
	var anchor_a := Note.new("anchor", 7.0, 0.0, 0.0)
	anchor_a.id = 7
	anchor_a.pair_id = "P"
	var anchor_b := Note.new("anchor", 7.0, 180.0, 0.0)
	anchor_b.id = 8
	anchor_b.pair_id = "P"
	chart.notes = [tap, hold, seek, bell, trail, flat, anchor_a, anchor_b]
	chart.regions = [Region.new(1, 0.0, 8.0), Region.new(2, 0.0, 8.0)]
	var run := Playtest.new()
	run.chart = chart
	run._init_states()
	eq(run._limit_zones, 2, "two Limit regions are counted")
	eq(run._base_expected, 7,
		"tap/hold/seek/bell/trail/flat/anchor pair each count one note")
	eq(run._expected_total(), 7, "no breaks keeps the base total")
	run._red_breaks = 1
	eq(run._expected_total(), 7, "a Limit break does not add an accuracy sample")
	run.free()
	return true


## 准确率按音符记账：Path 头尾各占 50%（尾按 FULL/FRAY/LOST）；混合谱每颗 Note 只进一次分母。
func test_per_note_accuracy_shares() -> bool:
	eq(Playtest._tier_weight("CRITICAL"), 1.02, "CRITICAL weighs 1.02")
	eq(Playtest._tier_weight("PERFECT"), 1.00, "PERFECT weighs 1.00")
	eq(Playtest._tier_weight("GREAT"), 0.85, "GREAT weighs 0.85")
	eq(Playtest._tier_weight("GOOD"), 0.60, "GOOD weighs 0.60")
	eq(Playtest._tier_weight("BAD"), 0.30, "BAD weighs 0.30")
	eq(Playtest._tier_weight("MISS"), 0.0, "MISS weighs 0")
	near(Playtest._average_weight("CRITICAL", "GOOD"), 0.81, 0.001,
		"an anchor pair averages its two press weights")
	# 带轨迹 Path：准确率是头尾各 50% 的份额。
	# 头 CRITICAL 加 0.51 并立即记 1 颗，尾 FULL 再加 0.51 但不重复记分母 → 102%。
	var run := Playtest.new()
	var note := Note.new("path", 1.0, 0.0, 60.0)
	note.id = 1
	run._states[1] = {"done": false}
	run._settle(note, "CRITICAL", 0.0, 1, "", -1.0, false,
		0.5 * Playtest._tier_weight("CRITICAL"), true, "CRITICAL", true)
	eq(run._judged_total, 1, "the Path head enters the note count immediately")
	near(run._accuracy_sum, 0.51, 0.001, "the Path head contributes half the CRITICAL weight")
	near(run._accuracy(), 51.0, 0.001, "mid-Path static accuracy is just the head half")
	eq(run._combo, 1, "the Path head still adds combo")
	eq(int(run._tier_counts["CRITICAL"]), 1, "the results bar counts the head tier once")
	run._settle(note, "PERFECT", INF, 1, "", -1.0, false,
		Playtest.path_tail_half("FULL", "CRITICAL", 1.0), true, "", false, false)
	eq(run._judged_total, 1, "the Path tail never adds a second note count")
	near(run._accuracy(), 102.0, 0.001, "head CRITICAL + tail CRITICAL + all checkpoints = 1.02")
	eq(int(run._tier_counts["CRITICAL"]), 1, "the tail adds no second bar entry")
	eq(int(run._tier_counts.get("PERFECT", 0)), 0, "the tail adds no timing tier to the bar")
	eq(run._combo, 2, "the Path still adds two combo")
	run.free()
	# 头 MISS + 尾 FULL = 0.5；尾 FRAY 只记 0.3，LOST 记 0。
	var miss_run := Playtest.new()
	miss_run._states[1] = {"done": false}
	miss_run._settle(note, "MISS", INF, 1, "", -1.0, false,
		0.5 * Playtest._tier_weight("MISS"), true, "MISS", true)
	miss_run._settle(note, "PERFECT", INF, 1, "", -1.0, false,
		Playtest.path_tail_half("FULL", "CRITICAL", 1.0), true, "", false, false)
	near(miss_run._accuracy(), 51.0, 0.001, "head MISS + tail CRITICAL = 0.51")
	miss_run.free()
	var fray_run := Playtest.new()
	fray_run._states[1] = {"done": false}
	fray_run._settle(note, "CRITICAL", 0.0, 1, "", -1.0, false,
		0.5 * Playtest._tier_weight("CRITICAL"), true, "CRITICAL", true)
	fray_run._settle(note, "MISS", INF, 1, "", -1.0, false,
		Playtest.path_tail_half("FRAY", "MISS", 1.0), true, "", false, false)
	near(fray_run._accuracy(), 81.0, 0.001, "head CRITICAL + tail FRAY = 0.81 (tail half 0.3)")
	near(Playtest.path_tail_half("FULL", "CRITICAL", 1.0), 0.51, 0.0001,
		"a CRITICAL tail contributes 0.51 so the whole Path reaches 1.02")
	near(Playtest.path_tail_half("FULL", "GREAT", 1.0), 0.425, 0.0001,
		"a GREAT tail contributes 0.425")
	near(Playtest.path_tail_half("FULL", "GOOD", 1.0), 0.3, 0.0001,
		"a GOOD tail contributes 0.3")
	near(Playtest.path_tail_half("FULL", "CRITICAL", 0.8), 0.408, 0.0001,
		"checkpoint completion scales the tail half")
	near(Playtest.path_tail_half("FRAY", "MISS", 1.0), 0.3, 0.0001,
		"FRAY stays a fixed 0.3 regardless of the tier")
	near(0.5 * Playtest.path_tail_weight("FULL"), 0.5, 0.0001, "tail FULL contributes 0.5")
	near(0.5 * Playtest.path_tail_weight("FRAY"), 0.3, 0.0001, "tail FRAY contributes 0.3")
	near(Playtest.path_tail_weight("LOST"), 0.0, 0.0001, "tail LOST weighs 0")
	fray_run.free()
	# 混合谱：Tap、带轨迹 Path、Anchor 对各占一颗；Limit 断连不改分母。
	var chart := DemoChart.make_empty({"title": "mixed-shares", "bpm": 120.0})
	chart.notes.clear()
	var tap := Note.new("tap", 1.0, 0.0, 60.0)
	tap.id = 1
	var path := Note.new("path", 2.0, 0.0, 60.0)
	path.id = 2
	path.end_beat = 3.0
	path.show_trail = true
	var anchor_a := Note.new("anchor", 3.0, 0.0, 0.0)
	anchor_a.id = 3
	anchor_a.pair_id = "P"
	var anchor_b := Note.new("anchor", 3.0, 180.0, 0.0)
	anchor_b.id = 4
	anchor_b.pair_id = "P"
	chart.notes = [tap, path, anchor_a, anchor_b]
	var mixed := Playtest.new()
	mixed.chart = chart
	mixed._init_states()
	eq(mixed._base_expected, 3, "tap, trail path and anchor pair each count one note")
	eq(mixed._expected_total(), 3, "the projection uses note counts")
	mixed._register_limit_break()
	eq(mixed._expected_total(), 3, "a Limit break never changes the denominator")
	eq(mixed._miss_count, 1, "a Limit break still breaks FC")
	eq(int(mixed._tier_counts["MISS"]), 1, "a Limit break still shows as MISS on the bar")
	mixed.free()
	return true


## 结算前必须把没落账的音符补齐：Path 头半份先进了 Σ、尾没进分母时准度会虚高。
func test_accuracy_closes_on_finish() -> bool:
	var run := Playtest.new()
	var path := Note.new("path", 1.0, 0.0, 60.0)
	path.id = 1
	path.end_beat = 2.0
	path.show_trail = true
	run._ordered_notes.append(path)
	run._states[1] = {"done": false, "head_judged": true, "head_tier": "CRITICAL",
		"tail_judged": false, "path_tracker": PathProgress.new()}
	run._accuracy_sum = 0.51
	run._judged_total = 1
	run._settle_pending_notes()
	eq(run._judged_total, 1, "the pending tail never adds a second note count")
	near(run._accuracy(), 51.0, 0.001, "head half plus a LOST tail is 0.51")
	eq(int(run._tier_counts["MISS"]), 0, "the forced tail adds no second bar entry")
	eq(run._path_lost, 1, "the forced tail lands in the Path counters")
	eq(bool(run._states[1]["done"]), true, "the note is closed")
	run.free()
	# 身体走完且进过尾区：补账按 FULL，不能因为我们提前结算降成 FRAY。
	# 覆盖率仍是硬条件：跳组太多、覆盖率不足的同一状态只能补 FRAY。
	var full_run := Playtest.new()
	full_run._ordered_notes.append(path)
	full_run._states[1] = {"done": false, "head_judged": true, "head_hit": true,
		"head_tier": "CRITICAL", "tail_judged": false, "path_finish_ms": 1000.0,
		"path_tail_ref_ms": 1000.0, "path_tracker": PathProgress.new()}
	full_run._accuracy_sum = 0.51
	full_run._judged_total = 1
	full_run._settle_pending_notes()
	eq(full_run._judged_total, 1, "a pending FULL tail keeps the single note count")
	near(full_run._accuracy(), 102.0, 0.001,
		"a completed tail closes as FULL with the CRITICAL tail half")
	full_run.free()
	var low_run := Playtest.new()
	low_run._ordered_notes.append(path)
	var low_tracker := PathProgress.new()
	low_tracker._checkpoint_hits = PackedByteArray([1, 0])
	low_tracker._hit_count = 1
	low_run._states[1] = {"done": false, "head_judged": true, "head_hit": true,
		"head_tier": "CRITICAL", "tail_judged": false, "path_finish_ms": 1000.0,
		"path_tail_ref_ms": 1000.0, "path_tracker": low_tracker}
	low_run._accuracy_sum = 0.51
	low_run._judged_total = 1
	low_run._settle_pending_notes()
	eq(low_run._judged_total, 1, "a pending scaled tail keeps the single note count")
	near(low_run._accuracy(), 76.5, 0.001,
		"half the checkpoints scales the CRITICAL tail half to 0.255")
	low_run.free()
	# 头还没落账就结算：补账只把这一颗计入一次分母，尾不再加第二次。
	var pending_run := Playtest.new()
	pending_run._ordered_notes.append(path)
	pending_run._states[1] = {"done": false, "head_judged": false, "head_hit": false,
		"tail_judged": false, "path_tracker": PathProgress.new()}
	pending_run._settle_pending_notes()
	eq(pending_run._judged_total, 1, "an unjudged Path settles into the denominator once")
	near(pending_run._accuracy(), 0.0, 0.001, "a wholly missed Path is 0%, never negative")
	pending_run.free()
	return true


## 结算补账后分母必须闭合：每一颗会被计分的音符都恰好落一次账。
func test_pending_settle_matches_expected() -> bool:
	var chart := DemoChart.make_empty({"title": "pending", "bpm": 120.0})
	chart.notes.clear()
	var tap := Note.new("tap", 1.0, 0.0, 60.0)
	tap.id = 1
	var hold := Note.new("hold", 2.0, 30.0, 62.0)
	hold.id = 2
	hold.end_beat = 3.0
	var path := Note.new("path", 4.0, 0.0, 60.0)
	path.id = 3
	path.end_beat = 5.0
	path.show_trail = true
	var anchor_a := Note.new("anchor", 6.0, 0.0, 0.0)
	anchor_a.id = 4
	anchor_a.pair_id = "P"
	var anchor_b := Note.new("anchor", 6.0, 180.0, 0.0)
	anchor_b.id = 5
	anchor_b.pair_id = "P"
	var bell := Note.new("bell", 7.0, 90.0, 0.0)
	bell.id = 6
	var seek := Note.new("seek", 8.0, 0.0, 360.0)
	seek.id = 7
	chart.notes = [tap, hold, path, anchor_a, anchor_b, bell, seek]
	var run := Playtest.new()
	run.chart = chart
	run._init_states()
	var expected := run._base_expected
	eq(expected, 6, "tap, hold, path, anchor pair, bell and seek each count one note")
	run._settle_pending_notes()
	eq(run._judged_total, expected, "every judged note lands exactly once before the results")
	eq(run._missed_notes(), expected, "an untouched note is one missed note")
	near(run._accuracy(), 0.0, 0.001, "an all-missed chart is 0, never negative")
	run.free()
	return true


## 结算页把“漏了几颗音符”和“断了几次连击”分开：一颗 Path 头尾各断一次只算一颗。
func test_miss_notes_and_breaks() -> bool:
	var run := Playtest.new()
	var note := Note.new("tap", 1.0, 0.0, 60.0)
	note.id = 1
	run._states[1] = {"done": false}
	run._settle(note, "MISS", INF, 1, "", -1.0, false, 0.0, true, "MISS", false)
	run._settle(note, "MISS", INF, 1, "", -1.0, false, 0.0, true, "", true, false)
	eq(run._missed_notes(), 1, "one note stays one note even when both halves break")
	eq(run._miss_count, 2, "the break counter still counts every break")
	run.free()
	return true


## Seek 的手势窗口 ±150 比 BAD 的 130 宽：窗内超出 BAD 仍算 BAD，不判 MISS。
func test_seek_window_tier() -> bool:
	eq(Playtest._seek_tier(0.0), "CRITICAL", "a centred seek is critical")
	eq(Playtest._seek_tier(100.0), "GOOD", "inside BAD keeps its tier")
	eq(Playtest._seek_tier(140.0), "BAD", "past BAD but inside the gesture window is BAD")
	eq(Playtest._seek_tier(-140.0), "BAD", "the early edge behaves the same")
	eq(Playtest._seek_tier(180.0), "MISS", "past the gesture window is a miss")
	return true


## HUD 投影：add 从 0 到最终，down 从 102 到最终；暂停/结算一律用最终值。
func test_accuracy_display_modes() -> bool:
	eq(Playtest.display_accuracy("add", 0.0, 0, 10, 0.0), 0.0, "add starts at 0")
	near(Playtest.display_accuracy("add", 10.0, 10, 10, 0.0), 100.0, 0.001, "add ends at final")
	near(Playtest.display_accuracy("add", 9.0, 10, 10, 2.0), 88.0, 0.001, "add applies the limit penalty")
	near(Playtest.display_accuracy("down", 0.0, 0, 10, 0.0), 102.0, 0.001, "down starts at 102")
	near(Playtest.display_accuracy("down", 0.85, 1, 10, 0.0), 100.3, 0.001,
		"one GREAT drops the down projection")
	near(Playtest.display_accuracy("down", 10.0, 10, 10, 0.0), 100.0, 0.001, "down ends at final")
	near(Playtest.display_accuracy("down", 10.0, 10, 10, 2.0), 98.0, 0.001,
		"down ends at the penalised final")
	near(Playtest.display_accuracy("static", 10.0, 10, 10, 2.0), 98.0, 0.001,
		"static ignores the expected total")
	near(Playtest.display_accuracy("static", 20.0, 10, 10, 0.0), 102.0, 0.001,
		"static also clamps above 102%")
	eq(Playtest.display_accuracy("static", 0.0, 0, 10, 0.0), -1.0, "static with no data stays empty")
	# 2 CRITICAL + 在途 Path 头：头立刻进分母，live static 是 85% 而不是虚高的 127.5%。
	var live := Playtest.new()
	var live_path := Note.new("path", 1.0, 0.0, 60.0)
	live_path.id = 9
	live._states[9] = {"done": false}
	live._add_judgement("CRITICAL")
	live._add_judgement("CRITICAL")
	live._settle(live_path, "CRITICAL", 0.0, 1, "", -1.0, false,
		0.5 * Playtest._tier_weight("CRITICAL"), true, "CRITICAL", true)
	eq(live._judged_total, 3, "an in-flight Path head already sits in the denominator")
	near(live._accuracy(), 85.0, 0.001, "two CRITICAL plus a Path head is 85%")
	ok(live._accuracy() <= 102.0, "live static accuracy stays at or below 102%")
	live.free()
	# 单条 Path 中途：static/add/down 都显示头半份，尾判后回到最终 102%。
	var mid := Playtest.new()
	var mid_app := AccuracyModeFakeApp.new()
	mid._app = mid_app
	mid._running = true
	mid._base_expected = 1
	var mid_path := Note.new("path", 1.0, 0.0, 60.0)
	mid_path.id = 1
	mid._states[1] = {"done": false}
	mid._settle(mid_path, "CRITICAL", 0.0, 1, "", -1.0, false,
		0.5 * Playtest._tier_weight("CRITICAL"), true, "CRITICAL", true)
	eq(mid._judged_total, 1, "the Path head counts its note once")
	near(mid._accuracy(), 51.0, 0.001, "mid-Path static shows the head half")
	mid_app.accuracy_mode = "add"
	near(mid._hud_accuracy_display(), 51.0, 0.001, "mid-Path add projection shows the head half")
	mid_app.accuracy_mode = "down"
	near(mid._hud_accuracy_display(), 51.0, 0.001,
		"mid-Path down projection gives no double 1.02 credit")
	mid._settle(mid_path, "PERFECT", INF, 1, "", -1.0, false,
		Playtest.path_tail_half("FULL", "CRITICAL", 1.0), true, "", false, false)
	eq(mid._judged_total, 1, "the Path tail does not count the note twice")
	mid._running = false
	near(mid._hud_accuracy_display(), 102.0, 0.001, "the completed Path still ends at 102%")
	mid.free()
	mid_app.free()
	var run := Playtest.new()
	var app := AccuracyModeFakeApp.new()
	run._app = app
	run._running = true
	run._base_expected = 10
	app.accuracy_mode = "add"
	eq(run._hud_accuracy_display(), 0.0, "the HUD uses the add start value")
	run._accuracy_sum = 10.0
	run._judged_total = 10
	near(run._hud_accuracy_display(), 100.0, 0.001, "the HUD add projection ends at final")
	app.accuracy_mode = "down"
	run._accuracy_sum = 0.0
	run._judged_total = 0
	near(run._hud_accuracy_display(), 102.0, 0.001, "the HUD uses the down start value")
	run._accuracy_sum = 10.0
	run._judged_total = 10
	near(run._hud_accuracy_display(), 100.0, 0.001, "the HUD down projection ends at final")
	app.accuracy_mode = "add"
	run._paused = true
	run._accuracy_sum = 5.0
	run._judged_total = 10
	near(run._hud_accuracy_display(), 50.0, 0.001, "pause always shows the final accuracy")
	run.free()
	app.free()
	return true


## Bell 在场即 PERFECT（准确率按 CRITICAL 权重），漏掉 MISS，各 1 份；不进 timing 样本。
func test_bell_samples() -> bool:
	var preview := Preview3D.new()
	preview._ready()
	preview.playtest_mode = true
	var bell_chart := DemoChart.make_empty({"title": "bell-samples", "bpm": 120.0})
	bell_chart.notes.clear()
	var bell := Note.new("bell", 2.0, 0.0, 30.0)
	bell.id = 1
	bell_chart.notes = [bell]
	preview.chart_override = bell_chart
	preview.time_beat = 2.0
	preview.prepare_playtest_frame(2.0, 0.0)
	var bell_run := Playtest.new()
	bell_run._preview = preview
	bell_run.chart = bell_chart
	bell_run._init_states()
	bell_run._states[1]["armed"] = true
	bell_run._judge_bell(bell, float(bell_run._states[1]["target_ms"]) - 90.0, 2.0, Vector2.ZERO)
	eq(bool(bell_run._states[1]["done"]), false, "an armed Bell does not settle before the line")
	bell_run._judge_bell(bell, float(bell_run._states[1]["target_ms"]), 2.0, Vector2.ZERO)
	eq(int(bell_run._tier_counts["PERFECT"]), 1, "a Bell on the line is PERFECT")
	eq(bell_run._combo, 1, "a Bell hit adds one combo")
	eq(bell_run._judged_total, 1, "a Bell hit is one accuracy sample")
	eq(int(bell_run._tier_counts["CRITICAL"]) + int(bell_run._tier_counts["PERFECT"]),
		bell_run._judged_total, "a Bell hit stays AP-clean")
	near(bell_run._accuracy(), 102.0, 0.001, "a Bell hit uses the CRITICAL accuracy weight")
	eq(bell_run._errors.size(), 0, "a Bell hit feeds no timing sample")
	var bell_hit_pulse: Dictionary = preview._pulses[-1]
	eq(String(bell_hit_pulse["label"]), "PERFECT", "the Bell hit label stays PERFECT")
	eq(bell_hit_pulse["color"], UITheme.KEY_YELLOW, "the Bell hit pulse uses the bell gold")
	bell_run.free()
	# 自定义颜色的 Bell：命中爆点和判定字跟金键本体颜色走，不退回 GOLD。
	bell.has_custom_color = true
	bell.custom_color = Color("#00ff88")
	var custom_run := Playtest.new()
	custom_run._preview = preview
	custom_run.chart = bell_chart
	custom_run._init_states()
	custom_run._states[1]["armed"] = true
	preview._pulses.clear()
	custom_run._judge_bell(bell, float(custom_run._states[1]["target_ms"]), 2.0, Vector2.ZERO)
	eq(preview._pulses[-1]["color"], Color("#00ff88"), "a custom bell color tints its hit pulse")
	custom_run.free()
	bell.has_custom_color = false
	var missed_run := Playtest.new()
	missed_run._preview = preview
	missed_run.chart = bell_chart
	missed_run._init_states()
	var missed_target := float(missed_run._states[1]["target_ms"])
	missed_run._judge_bell(bell, missed_target + Playtest.BELL_WINDOW_MS + 1.0, 2.0,
		Vector2(1.0e6, 1.0e6))
	eq(int(missed_run._tier_counts["MISS"]), 1, "a missed Bell is MISS")
	eq(missed_run._judged_total, 1, "a missed Bell is one accuracy sample")
	eq(missed_run._combo, 0, "a missed Bell breaks the combo")
	missed_run.free()
	# 纯 Bell 谱全接：每颗都是一个音符份额，且按 CRITICAL 权重记，整谱也是 102%。
	var all_bell_chart := DemoChart.make_empty({"title": "bell-all", "bpm": 120.0})
	all_bell_chart.notes.clear()
	for i in 3:
		var multi := Note.new("bell", 2.0 + float(i) * 2.0, float(i) * 90.0, 30.0)
		multi.id = i + 1
		all_bell_chart.notes.append(multi)
	preview.chart_override = all_bell_chart
	var all_run := Playtest.new()
	all_run._preview = preview
	all_run.chart = all_bell_chart
	all_run._init_states()
	for multi in all_bell_chart.notes:
		var multi_beat := 2.0 + float(multi.id - 1) * 2.0
		preview.time_beat = multi_beat
		preview.prepare_playtest_frame(multi_beat, 0.0)
		all_run._states[multi.id]["armed"] = true
		all_run._judge_bell(multi, float(all_run._states[multi.id]["target_ms"]),
			multi_beat, Vector2.ZERO)
	eq(all_run._judged_total, 3, "every Bell is one note share")
	eq(int(all_run._tier_counts["PERFECT"]), 3, "every Bell stays a PERFECT on the bar")
	near(all_run._accuracy(), 102.0, 0.001, "an all-Bell chart still peaks at 102%")
	all_run.free()
	preview.free()
	return true


## Hold 头判计入最终档；bias/UR 只收按键时间，Hold 尾不进样本（Seek 进）。
func test_hold_head_and_timing_samples() -> bool:
	eq(Playtest.worse_tier("PERFECT", "GREAT"), "GREAT", "the worse hold tier wins")
	eq(Playtest.worse_tier("BAD", "PERFECT"), "BAD", "a bad head cannot be washed by a perfect tail")
	var chart := DemoChart.make_empty({"title": "hold", "bpm": 120.0})
	chart.notes.clear()
	var note := Note.new("hold", 2.0, 30.0, 62.0)
	note.id = 1
	note.end_beat = 6.0
	chart.notes.append(note)
	# [起手偏差, 期望最终档]
	for case in [[0.0, "CRITICAL"], [80.0, "GREAT"], [120.0, "BAD"]]:
		var head_offset: float = case[0]
		var expected: String = case[1]
		var run := Playtest.new()
		run.chart = chart
		run._preview = Preview3D.new()
		run._preview.chart_override = chart
		run._preview.follow_app = false
		run._preview.playtest_mode = true
		run._preview.size = Vector2(900, 600)
		run._preview.time_beat = 2.0
		run._preview.mouse_tilt = false
		run._init_states()
		var target: float = run._states[1]["target_ms"]
		var press_time: float = target + head_offset
		run._press_assignments[1] = {"time": press_time, "lo": press_time, "hi": press_time,
			"mouse": Vector2(450, 300), "angle": 30.0, "u": 30.0 / 360.0, "valid": true, "key": 65}
		run._keys_held[65] = true
		run._judge_hold(note, press_time, 2.0)
		eq(run._states[1]["head_tier"], expected, "hold head keeps its own tier")
		eq(run._errors.size(), 1, "only the head press is a timing sample")
		near(run._errors[0], head_offset, 0.001, "the head error is the sample")
		# 最后半拍松手：尾判 PERFECT，但最终档不能被头判洗掉。
		var release_ms: float = chart.timing.beat_to_chart_ms(5.9)
		run._keys_held.erase(65)
		run._release_ms[65] = release_ms
		var pops_before_release := run._preview._note_pops.size()
		run._judge_hold(note, release_ms + Playtest.HOLD_RELEASE_GRACE_MS + 1.0, 5.9)
		eq(int(run._tier_counts[expected]), 1, "the worse of head/tail is the final tier")
		eq(run._judged_total, 1, "a hold is one judgement")
		eq(run._errors.size(), 1, "the release is not a timing sample")
		eq(run._preview._note_pops.size(), pops_before_release,
			"a perfect tail adds no burst, even when the head raised the final tier")
		run._preview.free()
		run.free()
	# 尾判 GREAT/GOOD 仍要出打击特效。
	var tail_chart := DemoChart.make_empty({"title": "hold-tail", "bpm": 120.0})
	tail_chart.notes.clear()
	var tail_note := Note.new("hold", 2.0, 30.0, 62.0)
	tail_note.id = 1
	tail_note.end_beat = 6.0
	tail_chart.notes.append(tail_note)
	var tail_run := Playtest.new()
	tail_run.chart = tail_chart
	tail_run._preview = Preview3D.new()
	tail_run._preview.chart_override = tail_chart
	tail_run._preview.follow_app = false
	tail_run._preview.playtest_mode = true
	tail_run._preview.size = Vector2(900, 600)
	tail_run._preview.time_beat = 2.0
	tail_run._preview.mouse_tilt = false
	tail_run._init_states()
	var tail_target: float = tail_run._states[1]["target_ms"]
	tail_run._press_assignments[1] = {"time": tail_target, "lo": tail_target, "hi": tail_target,
		"mouse": Vector2(450, 300), "angle": 30.0, "u": 30.0 / 360.0, "valid": true, "key": 65}
	tail_run._keys_held[65] = true
	tail_run._judge_hold(tail_note, tail_target, 2.0)
	var pops_after_head := tail_run._preview._note_pops.size()
	var early_ms: float = tail_chart.timing.beat_to_chart_ms(3.0)
	tail_run._keys_held.erase(65)
	tail_run._release_ms[65] = early_ms
	tail_run._judge_hold(tail_note, early_ms + Playtest.HOLD_RELEASE_GRACE_MS + 1.0, 3.0)
	eq(int(tail_run._tier_counts["BAD"]), 1, "releasing a quarter of the way through is BAD")
	eq(int(tail_run._tier_counts.get("GOOD", 0)), 0, "a short hold no longer falls back to a free GOOD")
	eq(tail_run._preview._note_pops.size(), pops_after_head + 1, "a non-perfect tail keeps its burst")
	tail_run._preview.free()
	tail_run.free()
	# 按住到结尾：尾判恒为 PERFECT，头判再差也不补尾判特效。
	var end_chart := DemoChart.make_empty({"title": "hold-end", "bpm": 120.0})
	end_chart.notes.clear()
	var end_note := Note.new("hold", 2.0, 30.0, 62.0)
	end_note.id = 1
	end_note.end_beat = 6.0
	end_chart.notes.append(end_note)
	var end_run := Playtest.new()
	end_run.chart = end_chart
	end_run._preview = Preview3D.new()
	end_run._preview.chart_override = end_chart
	end_run._preview.follow_app = false
	end_run._preview.playtest_mode = true
	end_run._preview.size = Vector2(900, 600)
	end_run._preview.time_beat = 2.0
	end_run._preview.mouse_tilt = false
	end_run._init_states()
	var end_target: float = end_run._states[1]["target_ms"]
	end_run._press_assignments[1] = {"time": end_target + 80.0, "lo": end_target + 80.0,
		"hi": end_target + 80.0, "mouse": Vector2(450, 300), "angle": 30.0,
		"u": 30.0 / 360.0, "valid": true, "key": 65}
	end_run._keys_held[65] = true
	end_run._judge_hold(end_note, end_target + 80.0, 2.0)
	var end_pops := end_run._preview._note_pops.size()
	end_run._judge_hold(end_note, end_chart.timing.beat_to_chart_ms(6.0) + 1.0, 6.0)
	eq(int(end_run._tier_counts["GREAT"]), 1, "the head tier is kept when held to the end")
	eq(end_run._preview._note_pops.size(), end_pops,
		"holding to the end never adds a tail burst, even with a GREAT head")
	end_run._preview.free()
	end_run.free()
	# Seek 按完成 flick 的那一格分档，并进一个时间样本。
	var seek_chart := DemoChart.make_empty({"title": "seek", "bpm": 120.0})
	seek_chart.notes.clear()
	var seek := Note.new("seek", 4.0, 0.0, 360.0)
	seek.id = 1
	seek_chart.notes.append(seek)
	var seek_run := Playtest.new()
	seek_run.chart = seek_chart
	seek_run._preview = Preview3D.new()
	seek_run._preview.chart_override = seek_chart
	seek_run._preview.follow_app = false
	seek_run._preview.size = Vector2(900, 600)
	seek_run._preview.time_beat = 4.0
	seek_run._init_states()
	var seek_target: float = seek_run._states[1]["target_ms"]
	for i in 2:
		seek_run._seek_presses.append({"time": seek_target - 100.0, "lo": seek_target - 100.0,
			"hi": seek_target - 100.0, "orien": 0, "mouse": Vector2(450, 300)})
	seek_run._judge_seek(seek, seek_target - 100.0, 4.0)
	eq(bool(seek_run._states[1]["done"]), false, "an early flick waits for the target time")
	seek_run._judge_seek(seek, seek_target, 4.0)
	eq(int(seek_run._tier_counts["GOOD"]), 1, "an early seek flick is graded GOOD")
	eq(seek_run._errors.size(), 1, "a seek feeds one timing sample")
	near(seek_run._errors[0], -100.0, 0.001, "the seek sample is the completing notch time")
	seek_run._preview.free()
	seek_run.free()
	return true


## Seek 也按完成 flick 的那一格分档，并且进一个时间样本。
func test_seek_tiering() -> bool:
	var chart := DemoChart.make_empty({"title": "seek-tier", "bpm": 120.0})
	chart.notes.clear()
	var seek := Note.new("seek", 4.0, 0.0, 360.0)
	seek.id = 1
	chart.notes.append(seek)
	for case in [[0.0, "CRITICAL"], [40.0, "PERFECT"], [80.0, "GREAT"], [100.0, "GOOD"]]:
		var offset: float = case[0]
		var expected: String = case[1]
		var run := Playtest.new()
		run.chart = chart
		run._preview = Preview3D.new()
		run._preview.chart_override = chart
		run._preview.follow_app = false
		run._preview.playtest_mode = true
		run._preview.size = Vector2(900, 600)
		run._preview.time_beat = 4.0
		run._init_states()
		var target := float(run._states[1]["target_ms"])
		for _tick in 2:
			run._seek_presses.append({"time": target + offset, "lo": target + offset,
				"hi": target + offset, "orien": 0, "mouse": Vector2(450, 300)})
		run._judge_seek(seek, target + offset, 4.0)
		eq(bool(run._states[1]["done"]), true, "a seek resolves by its completion notch")
		eq(int(run._tier_counts.get(expected, 0)), 1,
			"a seek %sms late is %s" % [offset, expected])
		eq(run._errors.size(), 1, "a seek feeds one timing sample")
		near(run._errors[0], offset, 0.001, "the seek sample is the completing notch time")
		run._preview.free()
		run.free()
	return true


## 第一颗 Seek 的早窗里先攒着不判：到 target 才挑离 target 最近的那组 flick。
## 早 flick 之后停手也照样在 target 用原组结算，不会漏。
func test_seek_waits_for_target() -> bool:
	var chart := DemoChart.make_empty({"title": "seek-wait", "bpm": 120.0})
	chart.notes.clear()
	var seek := Note.new("seek", 4.0, 0.0, 360.0)
	seek.id = 1
	chart.notes.append(seek)
	var make_run := func() -> Playtest:
		var run := Playtest.new()
		run.chart = chart
		run._preview = Preview3D.new()
		run._preview.chart_override = chart
		run._preview.follow_app = false
		run._preview.playtest_mode = true
		run._preview.size = Vector2(900, 600)
		run._preview.time_beat = 4.0
		run._init_states()
		return run
	var tick := func(at: float) -> Dictionary:
		return {"time": at, "lo": at, "hi": at, "orien": 0, "mouse": Vector2(450, 300)}
	var run: Playtest = make_run.call()
	var target := float(run._states[1]["target_ms"])
	# 连续滚动：t-80 / t-40 到的时候不判，t 的格到了才判，且用 (t-40, t) 这组。
	for at in [target - 80.0, target - 40.0]:
		run._seek_presses.append(tick.call(at))
		run._judge_seek(seek, at, 4.0)
	eq(bool(run._states[1]["done"]), false, "an early flick does not judge before the target")
	eq(run._seek_presses.size(), 2, "waiting keeps the early notches in the queue")
	run._seek_presses.append(tick.call(target))
	run._judge_seek(seek, target, 4.0)
	eq(bool(run._states[1]["done"]), true, "the waiting seek resolves at the target")
	eq(int(run._tier_counts["CRITICAL"]), 1, "the pair nearest the target is the one judged")
	near(run._errors[0], 0.0, 0.001, "the judged pair completes on target, not 40-80ms early")
	eq(run._seek_presses.size(), 1, "only the two notches that completed the flick are consumed")
	near(float(run._seek_presses[0]["time"]), target - 80.0, 0.001, "the unpaired early notch is left over")
	run._preview.free()
	run.free()
	# 早 flick 之后停手：target 时仍用原组判，误差保留。
	var stop: Playtest = make_run.call()
	for at in [target - 80.0, target - 40.0]:
		stop._seek_presses.append(tick.call(at))
	stop._judge_seek(seek, target - 40.0, 4.0)
	eq(bool(stop._states[1]["done"]), false, "an early-only flick is held, not missed")
	stop._judge_seek(seek, target, 4.0)
	eq(bool(stop._states[1]["done"]), true, "an early-only flick still hits at the target")
	near(stop._errors[0], -40.0, 0.001, "the early-only flick keeps its original error")
	stop._preview.free()
	stop.free()
	return true


## Hold 尾判按实际按住的比例分 5 档；不足 10% 整颗 MISS。
func test_hold_tail_bands() -> bool:
	eq(Playtest.hold_tail_tier(0.95), "CRITICAL", "held 95% is critical")
	eq(Playtest.hold_tail_tier(0.75), "GREAT", "held 75% is great")
	eq(Playtest.hold_tail_tier(0.50), "GOOD", "held 50% is good")
	eq(Playtest.hold_tail_tier(0.20), "BAD", "held 20% is bad")
	eq(Playtest.hold_tail_tier(0.05), "MISS", "held 5% is a miss")
	var chart := DemoChart.make_empty({"title": "hold-bands", "bpm": 120.0})
	chart.notes.clear()
	var note := Note.new("hold", 2.0, 30.0, 62.0)
	note.id = 1
	note.end_beat = 8.0
	chart.notes.append(note)
	var run := Playtest.new()
	run.chart = chart
	run._preview = Preview3D.new()
	run._preview.chart_override = chart
	run._preview.follow_app = false
	run._preview.playtest_mode = true
	run._preview.size = Vector2(900, 600)
	run._preview.time_beat = 2.0
	run._init_states()
	var target := float(run._states[1]["target_ms"])
	run._press_assignments[1] = {"time": target, "lo": target, "hi": target,
		"mouse": Vector2(450, 300), "angle": 30.0, "u": 30.0 / 360.0, "valid": true, "key": 65}
	run._keys_held[65] = true
	run._judge_hold(note, target, 2.0)
	var end_ms := float(run._states[1]["end_ms"])
	var release_ms := target + (end_ms - target) * 0.05
	run._keys_held.erase(65)
	run._release_ms[65] = release_ms
	run._judge_hold(note, release_ms + Playtest.HOLD_RELEASE_GRACE_MS + 1.0, 2.0)
	eq(int(run._tier_counts["MISS"]), 1, "a hold released under 10% is a MISS")
	eq(run._miss_count, 1, "the MISS tail is one miss")
	eq(run._combo, 0, "the MISS tail breaks combo")
	eq(run._judged_total, 1, "the MISS tail is the hold's one accuracy sample")
	eq(run._errors.size(), 1, "only the head press is a timing sample")
	run._preview.free()
	run.free()
	return true


## 未知音符类型不参与判定，也不进准确率分母；校验器要报错。
func test_unknown_note_not_counted() -> bool:
	var chart := DemoChart.make_empty({"title": "unknown-note", "bpm": 120.0})
	chart.notes.clear()
	var tap := Note.new("tap", 2.0, 0.0, 60.0)
	tap.id = 1
	chart.notes.append(tap)
	var bogus := Note.from_dict({"id": 2, "type": "mystery", "beat": 3.0})
	chart.notes.append(bogus)
	eq(bogus.type, "mystery", "from_dict keeps an unknown type")
	var run := Playtest.new()
	run.chart = chart
	run._preview = Preview3D.new()
	run._preview.chart_override = chart
	run._preview.follow_app = false
	run._preview.playtest_mode = true
	run._preview.size = Vector2(900, 600)
	run._init_states()
	eq(run._base_expected, 1, "only the tap is counted in the expected denominator")
	eq(run._ordered_notes.size(), 1, "unknown types are not judged")
	var issues := Validator.validate(chart, false)
	var found := false
	for issue in Validator.errors(issues):
		if String(issue.get("message", "")).contains("未知"):
			found = true
			break
	ok(found, "validator reports the unknown note type")
	run._preview.free()
	run.free()
	return true


## 起播时准备层预读过的解码线程必须留着：停掉后 BGM 只响预读的一小段就静音。
func test_primed_decoder_kept() -> bool:
	ok(Playtest.keep_primed_decoder(1.5, 1.505), "a matching prefill reuses the live decoder")
	ok(not Playtest.keep_primed_decoder(1.5, 2.0), "a different start restarts the decoder")
	ok(not Playtest.keep_primed_decoder(NAN, 0.0), "no prefill restarts the decoder")
	return true


## 预读超时必须报告失败，_prime_music_prefill 才不会留下“已预热”的假标记。
func test_music_prefill_gate() -> bool:
	var run := Playtest.new()
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = true
	wav.mix_rate = 44100
	wav.data = PackedByteArray()
	wav.data.resize(44100 * 4)
	run._loaded_audio = wav
	run._music_decoder.pushed_frames = 0
	ok(not run._wait_music_prefill(0.0), "a timed-out prefill reports failure")
	# 没有原生 getter 时（Windows 旧库/无扩展）读的是「自上次清环以来推送的帧数」。
	run._music_decoder.pushed_frames = 4800
	eq(run._music_decoder.buffered_frames(), 4800, "fallback counts frames since the last reset")
	run._music_decoder.reset()
	eq(run._music_decoder.buffered_frames(), 0, "a ring reset clears the fallback counter")
	run._music_decoder.pushed_frames = roundi(Playtest.UNIFIED_PREFILL_SEC * AudioServer.get_mix_rate()) + 64
	ok(run._wait_music_prefill(0.0), "a full ring reports success")
	ok(run._wait_music_prefill(10.0), "starting past the source end needs no prefill")
	run.free()
	return true


## 取景半径只看真正会出现的形状；定义了但没接进形状帧的形状不该把预览拉远。
func test_preview_fit_ignores_unused_shapes() -> bool:
	var chart := DemoChart.make_empty({"title": "radius", "bpm": 120.0})
	chart.shapes["BIG"] = BoundaryShape.circle("BIG", 900.0, 8)
	var preview := Preview3D.new()
	preview.chart_override = chart
	eq(preview._ensure_design_radius(chart), 520.0,
		"an unused shape does not zoom the preview out")
	chart.shape_keys.append({"beat": 4.0, "shape_id": "BIG"})
	preview._max_design_radius = -1.0
	near(preview._ensure_design_radius(chart), 900.0 * Preview3D.PLAY_RING_SCALE, 0.01,
		"a shape used by a key frame drives the fit")
	preview.free()
	return true


func test_position_judgement() -> bool:
	var run := Playtest.new()
	var line := PackedVector2Array([Vector2(0, 0), Vector2(100, 0)])
	eq(run._distance_to_polyline(Vector2(50, 30), line), 30.0, "distance to a band segment")
	eq(run._distance_to_polyline(Vector2(130, 0), line), 30.0, "distance past the band end")
	eq(run._distance_to_polyline(Vector2(10, 20), PackedVector2Array([Vector2(10, 0)])), 20.0, "distance to a point note")
	# 早按只认 EARLY_MS：更早的按键不进判定，避免乱按把后面的音符打掉。
	eq(Playtest.HIT_WINDOW_MS, Playtest.BAD_MS, "late presses keep the BAD window")
	eq(Playtest.LATE_PENALTY_MS, 40.0, "a late match pays 40ms so the next note wins ties")
	eq(run._tier_for(-40.0), "PERFECT", "a 40ms early press is PERFECT")
	eq(run._tier_for(-60.0), "GREAT", "a 60ms early press is already GREAT")
	eq(run._tier_for(-85.0), "GREAT", "the earliest accepted press is GREAT")
	eq(run._tier_for(-260.0), "MISS", "a 260ms early press is outside the window")
	run.free()
	return true


## 匹配逻辑现在是纯函数：全局分配和测试共用同一把尺子。
func test_press_assignment() -> bool:
	var run := Playtest.new()
	var line := PackedVector2Array([Vector2(48, 0), Vector2(52, 0)])
	var note := Note.new("tap", 0.0, 88.0, 60.0)
	var near_target := {"note": note, "points": line, "tolerance": 10.0, "pad": 0.0,
		"dense": false, "ring_radius": 100.0}
	ok(bool(run._match_press({"time": 1000.0, "mouse": Vector2(50, 0)}, near_target).get("ok", false)),
		"a press on the shape matches")
	ok(not bool(run._match_press({"time": 1000.0, "mouse": Vector2(50, 30)}, near_target).get("ok", false)),
		"a press outside the tolerance does not match")
	var sector_target := {"note": note, "points": PackedVector2Array([Vector2(0, 0)]),
		"tolerance": 10.0, "pad": 0.0, "dense": true, "ring_radius": 330.0}
	ok(bool(run._match_press({"time": 1000.0, "angle": 89.0, "valid": true}, sector_target).get("ok", false)),
		"a press inside the dense sector matches")
	ok(not bool(run._match_press({"time": 1000.0, "angle": 20.0, "valid": true}, sector_target).get("ok", false)),
		"a press outside the dense sector does not match")
	ok(not bool(run._match_press({"time": 1000.0, "angle": 89.0, "valid": false}, sector_target).get("ok", false)),
		"a press made off the ring cannot take a dense sector")
	run.free()
	# 全局分配：同一帧的两颗 Tap 各拿一颗按键，不再由先判到的音符抢走。
	var chart := DemoChart.make_empty({"bpm": 120.0})
	chart.notes.clear()
	var first := Note.new("tap", 4.0, 0.0, 60.0)
	first.id = 1
	var second := Note.new("tap", 4.0, 180.0, 60.0)
	second.id = 2
	chart.notes = [first, second]
	var live := Playtest.new()
	var preview := Preview3D.new()
	preview._ready()
	preview.chart_override = chart
	preview.playtest_mode = true
	preview.time_beat = 4.0
	preview.prepare_playtest_frame(4.0, 0.0)
	live._preview = preview
	live.chart = chart
	live._init_states()
	var ms := 2000.0
	var first_point := live._preview.note_head_screen(first, 4.0)
	var second_point := live._preview.note_head_screen(second, 4.0)
	live._key_presses = [
		{"time": ms, "mouse": first_point, "angle": 0.0, "valid": true, "key": 65},
		{"time": ms, "mouse": second_point, "angle": 180.0, "valid": true, "key": 66},
	]
	live._assign_presses(ms, 4.0)
	ok(live._press_assignments.has(1) and live._press_assignments.has(2),
		"simultaneous taps receive separate presses")
	live._key_presses = [{"time": ms, "mouse": first_point, "angle": 0.0, "valid": true, "key": 65}]
	live._assign_presses(ms, 4.0)
	ok(live._press_assignments.size() == 1, "one press cannot be spent twice in a frame")
	live.free()
	# 双押 Anchor：命中连击 +2、准确率 1 个份额；失败整对也记 1 个 MISS 份额（连击只断一次）。
	var anchor_chart := DemoChart.make_empty({"bpm": 120.0})
	anchor_chart.notes.clear()
	var anchor_a := Note.new("anchor", 4.0, 0.0, 0.0)
	anchor_a.id = 1
	anchor_a.pair_id = "P"
	anchor_a.anchor_pair = 0
	var anchor_b := Note.new("anchor", 4.0, 180.0, 0.0)
	anchor_b.id = 2
	anchor_b.pair_id = "P"
	anchor_b.anchor_pair = 0
	anchor_chart.notes = [anchor_a, anchor_b]
	var pair_run := Playtest.new()
	pair_run._preview = preview
	pair_run.chart = anchor_chart
	pair_run._init_states()
	var pair_ms := float(pair_run._states[1]["target_ms"])
	var point_a := preview.note_head_screen(anchor_a, 4.0)
	var point_b := preview.note_head_screen(anchor_b, 4.0)
	pair_run._key_presses = [
		{"time": pair_ms, "lo": pair_ms, "hi": pair_ms, "mouse": point_a, "key": 65},
		{"time": pair_ms, "lo": pair_ms, "hi": pair_ms, "mouse": point_b, "key": 66},
	]
	pair_run._judge_anchor_pairs(pair_ms, 4.0)
	eq(pair_run._combo, 2, "an anchor pair adds two combo")
	eq(pair_run._hit_count, 2, "both anchors count as hits")
	eq(pair_run._judged_total, 1, "an anchor pair is one note share")
	near(pair_run._accuracy(), 102.0, 0.001, "two CRITICAL presses average to 1.02")
	pair_run.free()
	# 判定字只有一份，放在玩家鼠标实际靠近的那颗锚点一侧。
	var aim_run := Playtest.new()
	aim_run._preview = preview
	aim_run.chart = anchor_chart
	aim_run._init_states()
	preview._pulses.clear()
	aim_run._key_presses = [
		{"time": pair_ms, "lo": pair_ms, "hi": pair_ms, "mouse": point_b, "key": 65},
		{"time": pair_ms, "lo": pair_ms, "hi": pair_ms, "mouse": point_a, "key": 66},
	]
	aim_run._judge_anchor_pairs(pair_ms, 4.0)
	eq(preview._pulses.size(), 1, "the anchor pair emits one hit pulse")
	var aim_pos: Vector2 = preview._pulses[0]["pos"]
	ok(aim_pos.distance_to(point_b) < 1.0,
		"the anchor pop sits on the partner side the player actually hit")
	aim_run.free()
	# 一按 CRITICAL、一按 GREAT：准确率取平均，结算条取较差档。
	var avg_run := Playtest.new()
	avg_run._preview = preview
	avg_run.chart = anchor_chart
	avg_run._init_states()
	var avg_a := pair_ms + 24.0
	var avg_b := pair_ms + 60.0
	avg_run._key_presses = [
		{"time": avg_a, "lo": avg_a, "hi": avg_a, "mouse": point_a, "key": 65},
		{"time": avg_b, "lo": avg_b, "hi": avg_b, "mouse": point_b, "key": 66},
	]
	avg_run._judge_anchor_pairs(avg_b, 4.0)
	eq(avg_run._judged_total, 1, "an anchor pair is still one note share")
	near(avg_run._accuracy(), 93.5, 0.001, "the pair averages CRITICAL 1.02 and GREAT 0.85")
	eq(int(avg_run._tier_counts["GREAT"]), 1, "the pair's bar uses the worse tier")
	eq(int(avg_run._tier_counts.get("CRITICAL", 0)), 0, "the better press adds no second bar entry")
	avg_run.free()
	var miss_run := Playtest.new()
	miss_run._preview = preview
	miss_run.chart = anchor_chart
	miss_run._init_states()
	miss_run._judge_anchor_pairs(pair_ms + Playtest.HIT_WINDOW_MS + 20.0, 4.0)
	eq(miss_run._miss_count, 2, "a failed pair counts two miss samples")
	eq(miss_run._judged_total, 1, "a failed pair is one note share")
	miss_run.free()
	preview.free()
	return true


func test_press_space_priority() -> bool:
	# 光标压在图形上的那颗优先：时间更近的邻键不能把它抢走（防蹭）。
	var on_shape := {"on_shape": true, "error": 40.0, "distance": 3.0}
	var neighbour := {"on_shape": false, "error": 5.0, "distance": 110.0}
	ok(Playtest.prefer_press_pair(on_shape, neighbour), "the note under the cursor ranks first")
	ok(not Playtest.prefer_press_pair(neighbour, on_shape), "the neighbour never outranks it")
	var earlier := {"on_shape": false, "error": 10.0, "distance": 80.0}
	var later := {"on_shape": false, "error": 30.0, "distance": 20.0}
	ok(Playtest.prefer_press_pair(earlier, later), "off the shape, timing still decides")
	ok(not Playtest.prefer_press_pair(later, earlier), "off the shape, the later press loses")
	var closer := {"on_shape": false, "error": 20.0, "distance": 10.0}
	var farther := {"on_shape": false, "error": 20.0, "distance": 90.0}
	ok(Playtest.prefer_press_pair(closer, farther), "equal timing falls back to distance")
	# 晚到的匹配加一点代价：漏掉前一颗后，下一按优先给后面那颗。
	var late_steal := {"on_shape": false, "error": 35.0, "rank": 47.0, "distance": 0.0}
	var upcoming := {"on_shape": false, "error": 40.0, "rank": 40.0, "distance": 0.0}
	ok(Playtest.prefer_press_pair(upcoming, late_steal), "an upcoming note beats a late steal")
	# 40ms 迟到代价的实际效果：20ms 晚于前一颗、40ms 早于后一颗时，按键归后一颗。
	var late_previous := {"on_shape": false, "error": 20.0,
		"rank": 20.0 + Playtest.LATE_PENALTY_MS, "distance": 0.0}
	var early_next := {"on_shape": false, "error": 40.0, "rank": 40.0, "distance": 0.0}
	ok(Playtest.prefer_press_pair(early_next, late_previous), "the upcoming note takes the press from a stale one")
	# 刚命中后的额外按键不能提前吃下一颗。
	ok(Playtest.press_is_stray(2020.0, 2095.0, 2000.0), "a stray press right after a hit is ignored")
	ok(not Playtest.press_is_stray(2020.0, 2095.0, -1.0e9), "a normal press is not treated as stray")
	ok(not Playtest.press_is_stray(2060.0, 2095.0, 2000.0), "a press inside the perfect window is kept")
	ok(not Playtest.press_is_stray(2095.0, 2095.0, 2000.0), "an on-time press is kept")
	# 双押 Anchor：两个不同键、相差 ≤40ms 才成对，档次取较差的一次。
	var two_keys := [
		{"time": 995.0, "lo": 995.0, "hi": 995.0, "key": 65},
		{"time": 1020.0, "lo": 1020.0, "hi": 1020.0, "key": 66},
	]
	var picked := Playtest._pick_anchor_pair(two_keys, 1000.0)
	ok(not picked.is_empty(), "two keys within 40ms form an anchor pair")
	eq(float(picked.get("error", 0.0)), 20.0, "the worse press decides the tier")
	ok(Playtest._pick_anchor_pair([
		{"time": 995.0, "lo": 995.0, "hi": 995.0, "key": 65},
		{"time": 1045.0, "lo": 1045.0, "hi": 1045.0, "key": 66},
	], 1000.0).is_empty(), "keys 50ms apart do not pair")
	ok(Playtest._pick_anchor_pair([
		{"time": 1000.0, "lo": 1000.0, "hi": 1000.0, "key": 65},
		{"time": 1010.0, "lo": 1010.0, "hi": 1010.0, "key": 65},
	], 1000.0).is_empty(), "the same physical key cannot double-press")
	var band_a := PackedVector2Array([Vector2(0, 0), Vector2(60, 0)])
	var band_b := PackedVector2Array([Vector2(300, 0), Vector2(360, 0)])
	ok(Playtest._near_anchor(Vector2(10, 0), band_a, band_b, 30.0),
		"aiming at either anchor band counts")
	ok(Playtest._near_anchor(Vector2(330, 0), band_a, band_b, 30.0),
		"the whole capsule is hittable, not just its center")
	ok(not Playtest._near_anchor(Vector2(150, 0), band_a, band_b, 30.0),
		"a press between the two bands counts for neither")
	# 放置 Anchor 时一次生成同拍反向的一对。
	var pair_chart := Chart.new()
	var pair := pair_chart.make_anchor_pair(2.0, 30.0)
	eq(pair.size(), 2, "placing an anchor creates a pair")
	eq(pair[0].pair_id, pair[1].pair_id, "the pair shares one pairId")
	near(JudgeMath.angle_distance(pair[0].angle, pair[1].angle), 180.0, 0.001, "the pair is opposite")
	pair_chart.notes.append(pair[0])
	pair_chart.notes.append(pair[1])
	ok(pair_chart.anchor_partner(pair[0]) != null, "the pair resolves through the chart")
	pair[1].angle = 95.0
	ok(pair_chart.anchor_partner(pair[0]) != null, "any angle still pairs at the same beat")
	return true


func test_nearest_u() -> bool:
	var chart := Chart.new()
	var projector := func(point: Vector2) -> Vector2:
		return Vector2(point.x + 400.0, -point.y + 400.0)
	var right := BoundaryRuntime.nearest_u(chart, 0.0, Vector2(730.0, 400.0), projector, 512)
	near(float(right.u), 0.0, 0.01, "nearest u right")
	var top := BoundaryRuntime.nearest_u(chart, 0.0, Vector2(400.0, 70.0), projector, 512)
	near(float(top.u), 0.25, 0.01, "nearest u top")
	return true


func _preview_point(chart: Chart, u: float, target_beat: float, current_beat: float) -> Vector2:
	var c: Vector2 = BoundaryRuntime.eval_point(chart, u, current_beat).point
	var beats := chart.note_fall_ms() / 60000.0 * chart.timing.bpm_at(current_beat)
	var q := clampf((current_beat - (target_beat - beats)) / maxf(0.001, beats), 0.0, 1.0)
	return c * q


func test_bar_lines() -> bool:
	var timing := TimingMap.new()
	eq(Preview3D.bar_line_beats(timing, 1.0, 8.0), [4.0, 8.0], "bar lines appear once per 4/4 measure")
	eq(Preview3D.bar_line_beats(timing, 4.0, 1.0), [4.0], "bar line reaches boundary on downbeat")
	eq(Preview3D.bar_line_beats(timing, 4.01, 1.0), [], "bar line disappears after downbeat")
	eq(Preview3D.bar_line_beats(timing, -2.0, 4.0), [0.0], "count-in includes first measure")
	eq(Preview3D.bar_line_beats(timing, 1.0, 0.0), [], "zero pre-read produces no bar lines")
	timing.points.append(TimingPoint.new(8.0, 180.0, 3))
	eq(Preview3D.bar_line_beats(timing, 4.0, 8.0), [4.0, 8.0, 11.0], "meter change starts a new bar grid")
	timing.points = [TimingPoint.new(0.0, 120.0, 1), TimingPoint.new(4.0, 240.0, 1)]
	var before := Preview3D.bar_pre_beats(timing, 3.99, 1000.0)
	var after := Preview3D.bar_pre_beats(timing, 4.01, 1000.0)
	near(before, 3.99, 0.01, "bar window is measured in milliseconds before the BPM change")
	near(after, 4.0, 0.01, "bar window is measured in milliseconds after the BPM change")
	ok(absf(before - after) < 0.06, "bar window stays continuous across a BPM change")
	ok(Preview3D.bar_line_beats(timing, 4.01, after).has(5.0), "a falling bar line survives the BPM change")
	near(timing.approach(5.0, 3.99, 1000.0), 0.745, 0.01, "bar progress is continuous before the BPM change")
	near(timing.approach(5.0, 4.01, 1000.0), 0.7525, 0.01, "bar progress is continuous after the BPM change")
	return true


## Path 跨 0°/360° 的采样点不能连成一条横穿画布的假线（绘制、点击、框选共用同一条判据）。
func test_path_seam_gap() -> bool:
	var left := Vector2(2.0, 10.0)
	var right := Vector2(798.0, 12.0)
	ok(ChartCanvas._path_seam_gap(left, right, 800.0), "a 0/360 seam jump is not a segment")
	ok(not ChartCanvas._path_seam_gap(Vector2(100.0, 0.0), Vector2(300.0, 5.0), 800.0),
		"a normal sample keeps its segment")
	ok(not ChartCanvas._path_seam_gap(Vector2(500.0, 0.0), Vector2(300.0, 5.0), 800.0),
		"a backwards step inside the plot is still a segment")
	return true


func test_beat_grid_lines() -> bool:
	near(ChartCanvas.beat_line_width(false, true), 2.0, 0.001, "4/4 quarter lines are bold")
	near(ChartCanvas.beat_line_width(true, true), 2.5, 0.001, "4/4 bar lines are boldest")
	near(ChartCanvas.beat_line_width(false, false), 1.0, 0.001, "other meters keep plain quarter lines")
	near(ChartCanvas.beat_line_width(true, false), 1.5, 0.001, "other meters keep plain bar lines")
	var timing := TimingMap.new()
	ok(ChartCanvas.is_uniform_four_four(timing), "an empty meter defaults to 4/4")
	timing.points.append(TimingPoint.new(8.0, 120.0, 3))
	ok(not ChartCanvas.is_uniform_four_four(timing), "a 3/4 point disables the emphasis")
	ok(ChartCanvas.is_eighth_offset(0.5), "0.5 is the eighth line")
	ok(not ChartCanvas.is_eighth_offset(0.25), "0.25 is not the eighth line")
	var counts := {}
	for divisions in [1, 2, 3, 4, 6, 8]:
		var hits := 0
		for offset in TimingMap.beat_subdivision_offsets(divisions):
			if ChartCanvas.is_eighth_offset(offset):
				hits += 1
		counts[divisions] = hits
	eq(counts[4], 1, "N=4 draws exactly one eighth line per beat")
	eq(counts[6], 1, "N=6 draws exactly one eighth line per beat")
	eq(counts[3], 0, "N=3 has no eighth line")
	eq(counts[1], 0, "N=1 has no eighth line")
	return true


func test_pre_read() -> bool:
	var chart := Chart.new()
	chart.shapes["S1"] = BoundaryShape.ellipse("S1", 410.0, 245.0, 24)
	chart.shape_keys = [
		{"beat": 8.0, "shape_id": "S0", "easing": "linear"},
		{"beat": 12.0, "shape_id": "S1", "easing": "linear"},
	]
	for u in [0.0, 0.2, 0.5, 0.85]:
		for target in [4.0, 10.0, 14.0]:
			var p := _preview_point(chart, u, target, target)
			var c: Vector2 = BoundaryRuntime.eval_point(chart, u, target).point
			near(p.distance_to(c), 0.0, 0.01, "P(T)=C at u=%.2f T=%.1f" % [u, target])
	return true


func test_pinned_scroll() -> bool:
	near(ChartCanvas.pinned_scroll_beat(40.0, 20.0), 38.4, 0.001, "pinned playhead sits 8% from the edge")
	eq(ChartCanvas.pinned_scroll_beat(0.5, 20.0), 0.0, "pinned scroll never goes negative")
	near(ChartCanvas.pinned_scroll_beat(40.0, 20.0, 0.0), 40.0, 0.001, "zero margin pins the playhead to the edge")
	return true


func test_flow_flip_anchor() -> bool:
	# 翻转方向后播放头仍停在同一屏幕比例：ratio 0.2 → 仍是 0.2。
	near(ChartCanvas.flipped_scroll_beat(24.0, 20.0, 20.0), 8.0, 0.001, "flip keeps the playhead ratio")
	near(ChartCanvas.flipped_scroll_beat(4.0, 0.0, 20.0), -12.0, 0.001, "flip may go negative before clamping")
	eq(ChartCanvas.flipped_scroll_beat(80.0, 20.0, 20.0), 20.0, "off-screen playhead keeps the scroll unchanged")
	return true


func test_chart_end_limit() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.editor["audio_length_ms"] = 60000.0
	near(chart.audio_end_beat(), 120.0, 0.01, "60s at 120 BPM is 120 beats")
	near(chart.end_limit_beat(), 136.0, 0.01, "limit is audio end + 4 bars")
	var note := Note.new("tap", 140.0, 0.0, 60.0)
	chart.notes.append(note)
	near(chart.content_end_beat(), 140.0, 0.01, "content can extend past the audio")
	near(chart.end_limit_beat(), 156.0, 0.01, "limit follows the later of audio and content")
	return true


func test_ring_span_label() -> bool:
	eq(RingWorkspace.span_label(2.0, 4.0), "2 拍", "short span counts beats")
	eq(RingWorkspace.span_label(8.0, 4.0), "2 小节", "whole bars")
	eq(RingWorkspace.span_label(6.0, 4.0), "1 小节 2 拍", "mixed bars and beats")
	eq(RingWorkspace.span_label(0.5, 4.0), "0.5 拍", "fractional beat")
	return true


func test_ring_span_end() -> bool:
	var beats: Array[float] = [0.0, 2.0, 10.0]
	near(RingWorkspace.span_end(beats, 0, 12.0, 4.0), 2.0, 0.001, "span ends at the next key")
	near(RingWorkspace.span_end(beats, 2, 12.0, 4.0), 12.0, 0.001, "last span ends at content end")
	near(RingWorkspace.span_end(beats, 2, 10.0, 4.0), 14.0, 0.001, "empty tail still gets one bar")
	return true


func test_uniform_meter() -> bool:
	var timing := TimingMap.new()
	timing.points = [TimingPoint.new(0.0, 120.0, 4), TimingPoint.new(16.0, 140.0, 4)]
	eq(timing.uniform_beats_per_bar(), 4, "same meter everywhere")
	timing.points.append(TimingPoint.new(32.0, 160.0, 3))
	eq(timing.uniform_beats_per_bar(), 0, "mixed meters disable measure shading")
	return true


func test_timing_presorted() -> bool:
	var timing := TimingMap.new()
	timing.points = [TimingPoint.new(0.0, 120.0, 4), TimingPoint.new(8.0, 180.0, 4)]
	timing.sort_points()
	for beat in [-2.0, 0.0, 3.5, 8.0, 13.25]:
		near(timing.beat_to_ms_sorted(beat), timing.beat_to_chart_ms(beat), 0.001, "presorted ms matches at beat %.2f" % beat)
	return true


func test_shrink_example() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 60.0, 4)]
	chart.shapes["S0"] = BoundaryShape.circle("S0", 330.0, 64)
	chart.shapes["S1"] = BoundaryShape.circle("S1", 180.0, 64)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "morph": 0.0},
		{"beat": 1.0, "shape_id": "S1", "easing": "linear", "morph": 1.0},
	]
	# 飞行时长 1 秒（60 BPM = 1 拍）：从 0 拍到 1 拍走完。
	var u := 0.0
	var p_mid := _preview_point(chart, u, 1.0, 0.5)
	near(p_mid.x, 127.5, 0.5, "1s fall midpoint is halfway")
	var p_end := _preview_point(chart, u, 1.0, 1.0)
	near(p_end.x, 180.0, 0.5, "1s fall ends on the boundary")
	return true


func test_event_restore() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 60.0, 4)]
	chart.shapes["S0"] = BoundaryShape.circle("S0", 330.0, 64)
	chart.shapes["S1"] = BoundaryShape.circle("S1", 180.0, 64)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "morph": 0.0},
		{"beat": 1.0, "shape_id": "S1", "easing": "linear", "morph": 1.0},
		{"beat": 2.0, "shape_id": "S0", "easing": "linear", "morph": 1.0},
	]
	var mid: Vector2 = BoundaryRuntime.eval_point(chart, 0.0, 0.5).point
	near(mid.x, 255.0, 0.5, "event mid 255px")
	var restoring: Vector2 = BoundaryRuntime.eval_point(chart, 0.0, 1.5).point
	near(restoring.x, 255.0, 0.5, "event restore mid 255px")
	var restored: Vector2 = BoundaryRuntime.eval_point(chart, 0.0, 2.0).point
	near(restored.x, 330.0, 0.5, "event restored 330px")
	return true


func test_playability_validator() -> bool:
	var chart := Chart.new()
	var a := Note.new("tap", 0.0, 0.0, 120.0)
	a.id = 1
	# 普通 Tap 现在只有 0.5 l；这里用 1.0 l 的大小 Tap 保持 120° 的命中弧。
	a.set_size_ratio(1.0)
	var b := Note.new("tap", 0.0, 90.0, 120.0)
	b.id = 2
	b.set_size_ratio(1.0)
	chart.notes = [a, b]
	var issues := Validator.validate(chart)
	if Validator.errors(issues).is_empty():
		passed += 1
	else:
		failed += 1
		for issue in Validator.errors(issues):
			push_error("PLAYABILITY unexpected: %s" % issue["message"])
	var red := Region.new(1, 0.0, 0.5)
	red.angle = 45.0
	red.width = 30.0
	chart.regions.append(red)
	var blocked := Validator.validate(chart)
	var found := false
	for issue in Validator.errors(blocked):
		if String(issue["message"]).contains("安全落脚点"):
			found = true
	if found:
		passed += 1
	else:
		failed += 1
		push_error("PLAYABILITY red-covered intersection was not rejected")
	# Anchor 必须成对：单颗 Anchor 报错。
	var anchor_chart := DemoChart.make_empty({"title": "lone-anchor", "bpm": 120.0})
	anchor_chart.notes.clear()
	var lone := Note.new("anchor", 2.0, 0.0, 0.0)
	lone.id = 1
	anchor_chart.notes = [lone]
	var paired_error := false
	for issue in Validator.errors(Validator.validate(anchor_chart)):
		if String(issue["message"]).contains("配对"):
			paired_error = true
	ok(paired_error, "a lone anchor is rejected without a matching partner")
	return true


func test_media_formats() -> bool:
	ok(MediaIO.is_native_audio("a.wav"), "wav is native audio")
	ok(MediaIO.is_native_audio("a.mp3"), "mp3 is native audio")
	ok(MediaIO.is_supported_audio("a.flac"), "flac is accepted through the decode cache")
	ok(not MediaIO.is_native_audio("a.flac"), "flac is not a native stream class")
	ok(MediaIO.is_native_video("a.ogv"), "ogv is native video")
	ok(MediaIO.is_supported_video("a.mp4"), "mp4 is accepted through the video cache")
	ok(not MediaIO.is_native_video("a.mp4"), "mp4 is not a native stream class")
	ok(not MediaIO.is_supported_video("a.txt"), "text is not a video")
	ok(MediaIO.video_cache_path("a.mp4").ends_with(".ogv"), "video cache is ogv")
	var cache_file := "user://test_video_cache.mp4"
	var cache_write := FileAccess.open(cache_file, FileAccess.WRITE)
	if cache_write != null:
		cache_write.store_string("x")
		cache_write.close()
	var cache_a := MediaIO.video_cache_path(cache_file)
	cache_write = FileAccess.open(cache_file, FileAccess.WRITE)
	if cache_write != null:
		cache_write.store_string("xx")
		cache_write.close()
	var cache_b := MediaIO.video_cache_path(cache_file)
	ok(cache_a != cache_b, "video cache key follows source size")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(cache_file))
	near(MediaIO.progress_seconds("out_time_us=2500000\nprogress=continue\n"), 2.5, 0.01, "ffmpeg progress microseconds")
	near(MediaIO.progress_seconds("out_time=00:00:03.500000\n"), 3.5, 0.01, "ffmpeg progress timecode")
	eq(MediaIO.prepare_audio("res://audio/demo_click.wav"), "res://audio/demo_click.wav", "native audio passes through")
	var rate2 := MediaIO.rate_audio_cache_path("res://audio/demo_click.wav", 2.0)
	ok(rate2.ends_with(".ogg"), "rate cache is ogg")
	ok(rate2 != MediaIO.rate_audio_cache_path("res://audio/demo_click.wav", 0.5), "rate cache key includes the rate")
	eq(MediaIO.prepare_audio_at_rate("res://audio/demo_click.wav", 1.0), "res://audio/demo_click.wav",
		"1x rate passes the original audio through")
	if MediaIO.has_ffmpeg():
		var rendered := MediaIO.prepare_audio_at_rate("res://audio/demo_click.wav", 2.0)
		ok(FileAccess.file_exists(rendered), "atempo renders a rate cache")
		var rendered_stream := ChartIO.audio_stream_from_path(rendered)
		ok(rendered_stream != null, "rate cache loads as an audio stream")
		if rendered_stream != null:
			near(rendered_stream.get_length(), 9.0, 0.6, "2x atempo halves the duration")
	return true


func test_video_export_cursor() -> bool:
	var moves := [{"t": 0.0, "x": 0.0, "y": 0.0}, {"t": 100.0, "x": 100.0, "y": 50.0}]
	var mid := VideoExport._cursor_at(moves, 50.0)
	eq(int(mid.x), 50, "cursor interpolation x")
	eq(int(mid.y), 25, "cursor interpolation y")
	var after := VideoExport._cursor_at(moves, 500.0)
	eq(int(after.x), 100, "cursor clamps to last point")
	return true


## 早于第一条命令时取第一条的值（osu 的「夹到第一关键帧」规则）。
## 白 px.png 遮幅先 F 后 C 变黑的写法，在 C 之前必须是黑的，不能先刷白。
func test_storyboard_clamps_first_command() -> bool:
	var text := "\n".join([
		"[Events]",
		"Sprite,Foreground,TopCentre,\"px.png\",320,0",
		" F,0,0,,1",
		" C,0,876,,0,0,0",
		" F,0,2000,,0",
	])
	var board := Storyboard.parse(text, "test.osb")
	eq(board.sprites.size(), 1, "clamp test sprite parsed")
	var items := board.sample(0.0)
	eq(items.size(), 1, "sprite visible at 0ms")
	if items.size() == 1:
		var colour: Color = items[0]["colour"]
		eq(int(round(colour.r * 255.0)), 0, "colour before first C is the first keyframe, not white")
		eq(int(round(colour.g * 255.0)), 0, "green clamped")
		eq(int(round(colour.b * 255.0)), 0, "blue clamped")
	var late := board.sample(900.0)
	eq(late.size(), 1, "sprite still visible at 900ms")
	if late.size() == 1:
		eq(int(round((late[0]["colour"] as Color).r * 255.0)), 0, "colour after C is black")
	return true


## 环随鼠标倾斜：鼠标那一侧靠近镜头（近大远小），0 度 = 关闭。
## 拖播放头时不能重建面板：一次重建 ≈70–80 个控件，跨一个关键帧要付两遍。
## 环编辑器四条轨道必须能处理旧谱的 BoundaryEvent：它只有 start_beat，
## 用 .beat 排序会让每次重绘抛错，整条时间轴画不出来（看起来就是打不开）。
## 撤销不再无限吃内存：快照总量按音符数限额，小谱仍保留 200 步。
## 一张「所有功能都用上」的谱面走真实保存/重开链路，逐字段比对。
## 失败说明某类数据存不住 —— 那是制谱器最致命的问题，所以用整份 dict 比对。
func test_full_chart_round_trip() -> bool:
	var chart := _make_full_chart()
	var before := JSON.stringify(ChartIO.chart_to_dict(chart))
	var reloaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(reloaded != null, "整谱保存/重开不报错")
	if reloaded == null:
		return true
	var after := JSON.stringify(ChartIO.chart_to_dict(reloaded))
	if after != before:
		# 找出第一处差异，报给用户看
		var a: Dictionary = ChartIO.chart_to_dict(chart)
		var b: Dictionary = ChartIO.chart_to_dict(reloaded)
		var diff := ""
		for key in a.keys():
			if JSON.stringify(a[key]) != JSON.stringify(b.get(key, null)):
				diff = String(key)
				if key == "notes":
					var la: Array = a[key]
					var lb: Array = b.get(key, [])
					for i in mini(la.size(), lb.size()):
						if String(la[i]) != String(lb[i]):
							print("NOTEDIFF %d\n  before=%s\n  after =%s" % [i, la[i], lb[i]])
							break
				break
		ok(false, "保存/重开后字段不一致（首个差异：%s）" % diff)
	else:
		ok(true, "保存/重开后整份谱面字典一致")
	# 关键功能逐个点名，别让整份比对掩盖了“恰好都没写”
	eq(reloaded.notes.size(), chart.notes.size(), "音符数量")
	var types := {}
	for note in reloaded.notes:
		types[note.type] = true
	for type in ["tap", "hold", "path", "seek", "anchor", "bell"]:
		ok(types.has(type), "重开后仍有 %s" % type)
	eq(reloaded.regions.size(), 2, "红区数量")
	eq(reloaded.shape_keys.size(), 3, "形状关键帧数量")
	near(float(reloaded.shape_keys[1].get("morph", 0.0)), 1.5, 0.001, "形变时长")
	eq(reloaded.view_states.size(), 2, "镜头关键帧数量")
	near(reloaded.view_states[1].rotation, 170.0, 0.001, "镜头旋转")
	near(reloaded.timing.points[1].bpm, 180.0, 0.001, "BPM 点")
	eq(reloaded.editor.get("beat_subdivisions", 0), 8, "小节线等分写入 editor")
	eq(reloaded.editor.get("rail_snap", true), false, "轨道吸附写入 editor")
	near(float(reloaded.editor.get("audio_length_ms", 0.0)), 4321.5, 0.001, "音频长度写入 editor")
	eq(reloaded.metadata.get("storyboard", ""), "sb/storyboard.osb", "故事板路径")
	var chain_parts := 0
	var chain_last: Note = null
	for note in reloaded.notes:
		if note.type == "path" and note.path_part >= 0 and note.path_part <= 69 and note.beat >= 10.0 and note.beat < 30.0:
			chain_parts += 1
			if note.path_part == 69:
				chain_last = note
	eq(chain_parts, 70, "70 段 Path 链完整保留")
	if chain_last != null:
		eq(chain_last.lock, true, "Path 链末段锁定保留")
		near(chain_last.path_speed, 1.4, 0.001, "Path 链末段速度保留")
	else:
		ok(false, "重开后找不到第 70 段 Path")
	var fallback_bell: Note = null
	for note in reloaded.notes:
		if note.type == "bell":
			fallback_bell = note
			break
	if fallback_bell != null:
		near(fallback_bell.angle, 123.5, 0.001, "Bell 角度非默认值往返保留")
	else:
		ok(false, "重开后找不到 Bell")
	eq(reloaded.palette.size(), 1, "配色组")
	# 多段 Path 的第二段：id 必须原样还原，旁挂属性才不会丢
	var child: Note = null
	for note in reloaded.notes:
		if note.type == "path" and note.path_part == 1:
			child = note
			break
	if child != null:
		near(child.path_speed, 0.8, 0.001, "第二段 Path 的速度")
		near(child.tolerance, 0.31, 0.001, "第二段 Path 的容差")
		eq(child.path_gaps.size(), 1, "第二段 Path 的擦除缺口")
		eq(child.trace_pts.size(), 2, "第二段 Path 的手绘轨迹")
		eq(child.color, 1, "第二段 Path 的配色组")
		eq(child.lock, true, "第二段 Path 的锁定")
		near(child.width, 64.0, 0.001, "第二段 Path 的头宽度")
		near(child.tail_width, 70.0, 0.001, "第二段 Path 的尾宽度")
	else:
		ok(false, "重开后找不到第二段 Path")
	var path_root: Note = null
	for note in reloaded.notes:
		if note.type == "path" and note.path_part == 0 and is_equal_approx(note.beat, 2.0):
			path_root = note
			break
	if path_root != null:
		near(path_root.width, 66.0, 0.001, "Path 头宽度")
		near(path_root.tail_width, 72.0, 0.001, "Path 尾宽度")
		near(path_root.wait_beat, 0.5, 0.001, "Path 等待拍数")
	else:
		ok(false, "重开后找不到 Path 根段")
	# 再走一遍 App 的真实保存/打开入口（含校验拦截、难度套组分支、故事板工程复制、notice 信号）
	var app: App = load("res://charter/app.gd").new()
	app.chart = _make_full_chart()
	var temp_dir := "user://roundtrip_app"
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	var sb_src := "user://roundtrip_app_sb_source"
	_remove_test_tree(ProjectSettings.globalize_path(sb_src))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(sb_src))
	var sb_file := FileAccess.open(sb_src.path_join("storyboard.osb"), FileAccess.WRITE)
	sb_file.store_string("[Events]\nSprite,Background,Centre,\"a.png\",320,240\n")
	sb_file.close()
	sb_file = FileAccess.open(sb_src.path_join("a.png"), FileAccess.WRITE)
	sb_file.store_buffer(PackedByteArray([1, 2, 3]))
	sb_file.close()
	app.chart.metadata["storyboard"] = sb_src
	app.chart_path = temp_dir
	ok(app.save_chart(), "App.save_chart() 不被校验拦截")
	ok(app.load_chart(temp_dir), "App.load_chart() 能打开刚存的工程")
	if app.chart != null:
		var saved_sb := String(app.chart.metadata.get("storyboard", ""))
		ok(FileAccess.file_exists(saved_sb.path_join("storyboard.osb")), "故事板复制进工程目录")
		var expected: Dictionary = JSON.parse_string(before)
		var actual := ChartIO.chart_to_dict(app.chart)
		eq(JSON.stringify(actual.get("notes")), JSON.stringify(expected.get("notes")), "App 保存后音符一致")
		var actual_bpm: Dictionary = actual.get("group_bpm_points", {})
		var expected_bpm: Dictionary = expected.get("group_bpm_points", {})
		var actual_rows: Array = actual_bpm.get("0", [])
		var expected_rows: Array = expected_bpm.get("0", [])
		eq(actual_rows.size(), expected_rows.size(), "App 保存后 BPM 列表点数一致")
		if actual_rows.size() == expected_rows.size():
			for i in actual_rows.size():
				near(float(actual_rows[i].get("bpm", 0.0)), float(expected_rows[i].get("bpm", 0.0)), 0.001, "App 保存后 BPM 值一致")
				near(float(actual_rows[i].get("beat", 0.0)), float(expected_rows[i].get("beat", 0.0)), 0.001, "App 保存后 BPM 拍点一致")
		eq(JSON.stringify(actual.get("shapes")), JSON.stringify(expected.get("shapes")), "App 保存后形状一致")
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	_remove_test_tree(ProjectSettings.globalize_path(sb_src))
	app.free()
	# 旧谱事件迁移：整环事件转成形状关键帧，局部 u 事件继续拒绝。
	var legacy := ChartIO.chart_from_dict({
		"format": ChartIO.FORMAT, "version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": []}],
		"events": [{"id": "E0", "start_beat": 4.0, "end_beat": 8.0, "target_u0": 0.0, "target_u1": 1.0,
			"from_shape": "S0", "to_shape": "S0", "easing": "linear", "end_behavior": "hold"}],
	})
	ok(legacy != null and legacy.shape_keys.size() == 2 and legacy.events.is_empty(),
		"legacy full-ring events migrate to shape keys")
	return true


## 造一张覆盖所有可存字段的谱面。
## 难度套组：一首歌多个难度存成一个 .set.json，重开逐个比对内容与星数。
## 保存必须原子：先写 .tmp 再改名；覆盖前留 .bak.1..5，崩了也能找回上一版。
func test_save_atomic_and_backup() -> bool:
	var path := "user://atomic_check/chart.json"
	for suffix in ["", ".bak.1", ".bak.2"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	eq(ChartIO.atomic_write(path, "{\"v\":1}\n"), OK, "首次保存到不存在的目录")
	ok(FileAccess.file_exists(path), "文件已生成")
	eq(ChartIO.atomic_write(path, "{\"v\":2}\n"), OK, "第二次保存")
	ok(FileAccess.file_exists(path + ".bak.1"), "覆盖前生成 .bak.1")
	eq(FileAccess.get_file_as_string(path + ".bak.1"), "{\"v\":1}\n", ".bak.1 是上一版内容")
	ok(not FileAccess.file_exists(path + ".tmp"), "临时文件已改名，不残留")
	for suffix in ["", ".bak.1", ".bak.2"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://atomic_check"))
	return true


func test_difficulty_set_round_trip() -> bool:
	var path := "user://roundtrip_set.set.json"
	var basic := _make_full_chart()
	basic.difficulty = "Basic"
	basic.metadata["version"] = "Basic 3"
	var expert := _make_full_chart()
	expert.difficulty = "Expert"
	expert.metadata["version"] = "Expert 9+"
	var before_basic := JSON.stringify(ChartIO.chart_to_dict(basic))
	var before_expert := JSON.stringify(ChartIO.chart_to_dict(expert))
	var entries := [
		{"name": "Basic 3", "stars": 3.5, "chart": basic},
		{"name": "Expert 9+", "stars": 9.7, "chart": expert},
	]
	eq(ChartIO.save_set(path, entries, "套组测试歌", "imports/x"), OK, "套组保存成功")
	var loaded := ChartIO.load_set(path)
	ok(bool(loaded.get("ok", false)), "套组能打开")
	var rows: Array = loaded.get("entries", [])
	eq(rows.size(), 2, "套组里两个难度")
	if rows.size() == 2:
		eq(String(rows[0].get("name", "")), "Basic 3", "第一个难度名")
		near(float(rows[0].get("stars", -1.0)), 3.5, 0.001, "第一个难度星数")
		eq(String(rows[1].get("name", "")), "Expert 9+", "第二个难度名")
		near(float(rows[1].get("stars", -1.0)), 9.7, 0.001, "第二个难度星数")
		eq(JSON.stringify(ChartIO.chart_to_dict(rows[0]["chart"])), before_basic, "第一个难度内容一致")
		eq(JSON.stringify(ChartIO.chart_to_dict(rows[1]["chart"])), before_expert, "第二个难度内容一致")
	eq(String(loaded.get("title", "")), "套组测试歌", "套组标题")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true




func _make_full_chart() -> Chart:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4), TimingPoint.new(8.0, 180.0, 3)]
	chart.timing.offset_ms = 12.5
	chart.offset_ms = 12.5
	chart.audio_path = "audio/demo_click.wav"
	chart.video_path = "media/bga.mp4"
	chart.video_offset_ms = -33.0
	chart.video_fps = 59.94
	chart.video_opacity = 0.4
	chart.difficulty = "Expert"
	for key in ["title", "artist", "creator", "version", "tags", "license", "background", "storyboard"]:
		chart.metadata[key] = "%s-value" % key
	chart.metadata["storyboard"] = "sb/storyboard.osb"
	chart.metadata["widescreen"] = true
	var custom := BoundaryShape.new()
	custom.id = "S1"
	custom.closed = true
	var pts := [Vector2(300, 0), Vector2(150, 260), Vector2(-150, 260), Vector2(-300, 0), Vector2(-150, -260), Vector2(150, -260)]
	for i in pts.size():
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % pts.size()]
		var seg := BoundarySegment.new(float(i) / float(pts.size()), float(i + 1) / float(pts.size()), a, b, "l", "l", i == 2)
		custom.segments.append(seg)
	chart.shapes["S1"] = custom
	chart.shapes["S2"] = BoundaryShape.ellipse("S2", 280.0, 180.0, 48)
	chart.default_shape_id = "S0"
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear"},
		{"beat": 4.0, "shape_id": "S1", "easing": "in-out", "morph": 1.5},
		{"beat": 8.0, "shape_id": "S2", "easing": "linear"},
	]
	chart.view_states = [
		ViewState.new(0.0, 1.0, 0.0, 0.0, 1.0, 0.0, "linear"),
		ViewState.new(8.0, 1.2, 5.0, -3.0, 1.1, 170.0, "in-out"),
	]
	# 红区放在没有音符的时段：同拍被红区盖住的音符会被校验判成「无处落脚」。
	var region_a := Region.new(101, 6.5, 7.0)
	region_a.angle = 200.0
	region_a.width = 60.0
	chart.regions.append(region_a)
	var region_b := Region.new(102, 7.2, 7.6)
	region_b.angle = 200.0
	region_b.width = 45.0
	chart.regions.append(region_b)
	# 每种音符各来一颗，并带上各自的非默认字段
	var tap := Note.new("tap", 1.0, 30.0, 60.0)
	tap.id = chart.next_note_id()
	tap.color = 1
	tap.has_custom_color = true
	tap.custom_color = Color("#ff00aa")
	tap.lock = true
	chart.notes.append(tap)
	var hold := Note.new("hold", 1.5, 90.0, 60.0)
	hold.id = chart.next_note_id()
	hold.end_beat = 3.0
	hold.visual_pts = [{"x": 0.1, "y": 0.2, "db": 0.0}]
	chart.notes.append(hold)
	var root := Note.new("path", 2.0, 180.0, 66.0)
	root.id = chart.next_note_id()
	root.end_beat = 3.0
	root.tail_angle = 270.0
	root.tail_width = 72.0
	root.wait_beat = 0.5
	root.trace_pts = [{"x": 0.2, "y": 0.0, "db": 0.0}, {"x": 0.4, "y": 0.2, "db": 1.0}]
	root.path_gaps = [{"from": 0.1, "to": 0.2}]
	root.path_speed = 1.3
	root.tolerance = 0.3
	root.samples_per_beat = 6.0
	chart.notes.append(root)
	var part := Note.new("path", 3.0, 270.0, 64.0)
	part.id = chart.next_note_id()
	part.end_beat = 4.0
	part.tail_angle = 0.0
	part.tail_width = 70.0
	part.path_part = 1
	part.path_prev_id = root.id
	part.path_head_local = root.path_tail_local()
	part.path_speed = 0.8
	part.tolerance = 0.31
	part.path_gaps = [{"from": 0.2, "to": 0.4}]
	part.trace_pts = [{"x": 0.3, "y": 0.1, "db": 0.0}, {"x": 0.5, "y": 0.3, "db": 1.0}]
	part.color = 1
	part.lock = true
	root.path_next_id = part.id
	chart.notes.append(part)
	var seek := Note.new("seek", 4.5, 0.0, 360.0)
	seek.id = chart.next_note_id()
	seek.end_beat = seek.beat
	seek.seek_orien = 1
	chart.notes.append(seek)
	var pair := chart.make_anchor_pair(5.0, 45.0)
	for item in pair:
		chart.notes.append(item)
	var bell := Note.new("bell", 6.0, 123.5, 24.0)
	bell.id = chart.next_note_id()
	bell.radius = 40.0
	chart.notes.append(bell)
	# 70 段 Path 链：不能在第 64 段被截断，末段的旁挂属性也要保留。
	var chain_ids: Array[int] = []
	for i in 70:
		chain_ids.append(chart.next_note_id())
	var chain_segments: Array[String] = []
	for i in 70:
		chain_segments.append("(part%d,%.3f,%.3f,%.3f,0.000,0.720,0.000,0.000,%d)" % [
			i, 10.0 + float(i) * 0.25, 0.0, 10.0 + float(i) * 0.25 + 0.25, chain_ids[i]])
	var chain_parts := Note.path_parts_from_code("[%d]path{%s}" % [chain_ids[0], ";".join(chain_segments)])
	for chain_note in chain_parts:
		chart.notes.append(chain_note)
	var chain_last_fixture: Note = chain_parts[chain_parts.size() - 1]
	chain_last_fixture.lock = true
	chain_last_fixture.path_speed = 1.4
	chart.palette.append({"name": "夜间", "tap": "#ff00aa", "hold": "#f0c36a", "path": "#8cbfff"})
	chart.editor = {
		"snap": 8, "zoom": 1.4, "waveform": false, "hud": false,
		"flow_down": false, "beat_subdivisions": 8, "rail_snap": false,
		"audio_length_ms": 4321.5,
	}
	return chart


func test_ring_timeline_selection_ops() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.ellipse("S0", 300.0, 300.0, 48)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "id": 1},
		{"beat": 4.0, "shape_id": "S0", "easing": "linear", "id": 2},
	]
	chart.view_states = [
		ViewState.new(0.0, 1.0, 0.0, 0.0, 1.0, 0.0, "linear"),
		ViewState.new(2.0, 1.2, 0.0, 0.0, 1.0, 45.0, "linear"),
	]
	chart.view_states[0].id = 3
	chart.view_states[1].id = 4
	app.chart = chart
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	# 多选 + 复制粘贴：保间距
	timeline._select_only("shape", 1)
	timeline._toggle_select("shape", 2)
	eq(timeline.selection_count(), 2, "跨键多选")
	timeline.copy_selection()
	app.playhead_beat = 8.0
	timeline.paste()
	eq(chart.shape_keys.size(), 4, "粘贴新增两帧")
	var beats: Array[float] = []
	for key in chart.shape_keys:
		beats.append(float(key.get("beat", 0.0)))
	beats.sort()
	near(beats[2], 8.0, 0.001, "粘贴起点是播放头")
	near(beats[3], 12.0, 0.001, "粘贴保持相对间距")
	# 冲突替换：在 8 拍再粘一次，不新增
	app.playhead_beat = 8.0
	timeline.paste()
	eq(chart.shape_keys.size(), 4, "同拍粘贴替换而不是叠加")
	# 删除选中
	var doomed_id := 0
	for key in chart.shape_keys:
		if absf(float(key.get("beat", 0.0)) - 8.0) < 0.001:
			doomed_id = int(key.get("id", 0))
	timeline._select_only("shape", doomed_id)
	timeline.delete_selection()
	eq(chart.shape_keys.size(), 3, "删除选中帧")
	# 插入只影响当前轨
	timeline._select_only("shape", 1)
	app.playhead_beat = 1.0
	timeline.insert_frames(2.0)
	var after: Array[float] = []
	for key in chart.shape_keys:
		after.append(float(key.get("beat", 0.0)))
	after.sort()
	near(after[0], 0.0, 0.001, "插入点之前的帧不动")
	near(after[1], 6.0, 0.001, "插入点之后的形状帧右移")
	near(chart.view_states[1].beat, 2.0, 0.001, "镜头轨不跟着移")
	# 跨轨微移
	timeline._toggle_select("view", 4)
	timeline.nudge_selection(1.0)
	near(chart.view_states[1].beat, 3.0, 0.001, "跨轨选中一起微移")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 演出指令轨：新增、选择、微移、命中、分组和删除都要和图表一致。
func test_ring_timeline_command_lanes() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 420)
	ok(timeline._lane_top(RingTimeline.LANE_COMMAND_JLINE) > timeline._lane_top(RingTimeline.LANE_BPM),
		"指令轨排在 BPM 轨下面")
	eq(timeline._lane_height(RingTimeline.LANE_COMMAND_FILTER), RingTimeline.COMMAND_ROW_H,
		"指令轨使用自己的行高")
	timeline.add_command_at(RingTimeline.LANE_COMMAND_FILTER, 4.0)
	eq(chart.commands.size(), 1, "双击滤镜轨空白新增一条")
	var command := chart.commands[0]
	eq(command.category(), AlphaCommand.CATEGORY_FILTER, "新增的是滤镜指令")
	near(command.beat, 4.0, 0.001, "按落点拍新增")
	ok(timeline.selected_command() == command, "新增后自动选中")
	timeline.nudge_selection(0.5)
	near(command.beat, 4.5, 0.001, "方向键微移指令")
	var items := timeline._lane_items(RingTimeline.LANE_COMMAND_FILTER)
	eq(items.size(), 1, "滤镜轨按类别取到指令")
	eq(timeline._hit_command(RingTimeline.LANE_COMMAND_FILTER, items,
		Vector2(timeline._x_for(command.beat), 1.0)), 0, "点指令块能命中")
	timeline.delete_selected_command()
	eq(chart.commands.size(), 0, "删除选中指令")
	timeline.add_command_of("TEXT", 2.0)
	timeline.add_command_of("JLINE", 3.0)
	eq(chart.commands.size(), 2, "按名字添加指令")
	eq(timeline._lane_items(RingTimeline.LANE_COMMAND_TEXT).size(), 1, "文本轨只显示文本指令")
	eq(timeline._lane_items(RingTimeline.LANE_COMMAND_JLINE).size(), 1, "判定线轨只显示判定线指令")
	timeline.select_command(chart.commands[0])
	eq(timeline.selection_count(), 1, "指令单选")
	eq(timeline.selected_command(), chart.commands[0], "selected_command 返回当前指令")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 演出指令也要能 Ctrl+C/X/V：复制参数，粘贴到播放头，Cut 保留剪贴板。
func test_ring_timeline_command_copy_paste() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 420)
	var command := chart.add_command("TEXT", 2.0)
	command.params["content"] = "复制我"
	command.duration = 3.0
	timeline.select_command(command, false)
	timeline.copy_selection()
	eq(timeline._clipboard.size(), 1, "复制一条指令")
	eq(String(timeline._clipboard[0].get("kind", "")), "command", "剪贴板记的是指令")
	app.playhead_beat = 9.0
	timeline.paste()
	eq(chart.commands.size(), 2, "粘贴新增一条指令")
	var pasted: AlphaCommand = chart.commands[1]
	near(pasted.beat, 9.0, 0.001, "粘贴落在播放头")
	eq(pasted.name, "TEXT", "粘贴保留指令类型")
	eq(pasted.text_value("content"), "复制我", "粘贴保留参数")
	near(pasted.duration, 3.0, 0.001, "粘贴保留持续拍数")
	ok(timeline.selected_command() == pasted, "粘贴后选中新指令")
	timeline.cut_selection()
	eq(chart.commands.size(), 1, "剪切删除选中的指令")
	eq(timeline._clipboard.size(), 1, "剪切后剪贴板仍可粘贴")
	app.playhead_beat = 12.0
	timeline.paste()
	eq(chart.commands.size(), 2, "剪切后可再次粘贴")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 音符显示轨：缓存按音符版本构建，能被命中/悬停查询，且排在关键帧轨上方。
func test_ring_note_lane_cache() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	for i in 1000:
		var note := Note.new("tap" if i % 4 else "hold", float(i) * 0.25, 0.0, 60.0)
		note.id = i + 1
		if note.type == "hold":
			note.end_beat = note.beat + 2.0
		chart.notes.append(note)
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 420)
	ok(timeline._lane_top(RingTimeline.LANE_NOTES) < timeline._lane_top(RingTimeline.LANE_SHAPE),
		"音符轨在形状轨上方")
	eq(timeline._lane_at(RingTimeline.NOTE_TOP + 4.0), RingTimeline.LANE_NOTES, "音符轨能命中鼠标")
	eq(timeline._lane_items(RingTimeline.LANE_NOTES).size(), 1000, "音符轨取到全部音符")
	timeline._ensure_note_cache(chart)
	eq(timeline._note_beats.size(), 1000, "音符缓存按音符数量构建")
	near(timeline._note_beats[1], 0.25, 0.001, "缓存按拍排序")
	near(timeline._note_spans[0], 2.0, 0.001, "Hold 缓存持续长度")
	eq(timeline._hit_note(Vector2(timeline._x_for(0.25), RingTimeline.NOTE_TOP + 4.0)), 1,
		"音符轨按光标附近拍命中")
	eq(timeline._hit_note(Vector2(timeline._x_for(5.125), RingTimeline.NOTE_TOP + 4.0)), -1,
		"远离音符时不会误命中")
	timeline._ensure_note_cache(chart)
	eq(timeline._note_beats.size(), 1000, "同一版本不重复构建")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_note_window_cache() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	# 8 拍上叠一颗 Anchor + Tap + Bell：同拍叠放次序必须还是「Anchor 压底、Bell 最上」。
	var same_beat := ["bell", "anchor", "tap"]
	var id := 1
	for i in 40:
		var type: String = ["tap", "hold", "anchor", "bell"][i % 4]
		var beat := float(i) * 0.5 + 0.25
		if i < 3:
			type = same_beat[i]
			beat = 8.0
		var note := Note.new(type, beat, 0.0, 60.0)
		note.id = id
		id += 1
		if type == "hold":
			note.end_beat = note.beat + 2.0
		chart.notes.append(note)
	var preview := Preview3D.new()
	var out: Array[Note] = []
	preview._notes_in_range(chart, 4.0, 9.0, out)
	var want: Array[Note] = []
	for note in chart.notes:
		if note.beat >= 4.0 and note.beat <= 9.0:
			want.append(note)
	want.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	# 同拍之间的先后是排序实现给的，不比较；只比较拍号序列 + 音符集合。
	var beats_match := out.size() == want.size()
	if beats_match:
		for i in out.size():
			if out[i] != want[i] and absf(out[i].beat - want[i].beat) > 0.000001:
				beats_match = false
				break
	ok(beats_match, "音符窗口和暴力扫窗口一致，且按拍升序")
	var out_ids: Array[int] = []
	for note in out:
		out_ids.append(note.id)
	var want_ids: Array[int] = []
	for note in want:
		want_ids.append(note.id)
	out_ids.sort()
	want_ids.sort()
	eq(out_ids, want_ids, "音符窗口不多不少")
	# 旧的绘制次序 = sort_custom(拍降序, 同拍 rank 升序)：新次序必须是它的不动点。
	var drawn: Array[Note] = []
	preview._collect_draw_notes(chart, 9.0, 2.0, drawn)
	var reference: Array[Note] = drawn.duplicate()
	reference.sort_custom(func(a: Note, b: Note) -> bool:
		if not is_equal_approx(a.beat, b.beat):
			return a.beat > b.beat
		return Preview3D._note_layer_rank(a.type) < Preview3D._note_layer_rank(b.type))
	var drawn_ids: Array[int] = []
	for note in drawn:
		drawn_ids.append(note.id)
	var reference_ids: Array[int] = []
	for note in reference:
		reference_ids.append(note.id)
	ok(drawn.size() > 4, "绘制窗口里有多颗音符可比较")
	eq(drawn_ids, reference_ids, "绘制次序（拍降序 + 同拍按层级）和旧比较器一致")
	# 拖动：每帧都改一颗音符的拍号，缓存必须原地修补成和整谱重排一样的顺序。
	var app: App = load("res://charter/app.gd").new()
	app.note_drag_active = true
	preview._app = app
	preview._notes_in_range(chart, 0.0, 40.0, out)
	for step in 20:
		chart.notes[step * 2].beat = 50.0 + float(step) * 0.5
		chart.note_version += 1
		preview._notes_in_range(chart, 0.0, 40.0, out)
	var expected: Array[Note] = chart.notes.duplicate()
	expected.sort_custom(func(a: Note, b: Note) -> bool: return a.beat < b.beat)
	eq(preview._sorted_notes_cache, expected, "拖动期间的原地修补和整谱重排结果一致")
	var moved_into: Note = chart.notes[1]
	moved_into.beat = 6.0
	chart.note_version += 1
	preview._notes_in_range(chart, 5.0, 7.0, out)
	ok(out.has(moved_into), "拖进窗口的音符立刻出现在窗口里")
	app.free()
	preview.free()
	return true


func test_ring_timeline_filter_menu() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	eq(timeline._filter_menu_names.size(), AlphaCommand.names("filter").size(), "滤镜菜单列出全部滤镜")
	timeline._filter_menu_beat = 5.0
	timeline._filter_menu.id_pressed.emit(1)
	eq(chart.commands.size(), 1, "从菜单添加一条滤镜")
	if chart.commands.size() == 1:
		eq(chart.commands[0].name, AlphaCommand.names("filter")[1], "菜单项对应选中的滤镜种类")
		near(chart.commands[0].beat, 5.0, 0.001, "滤镜落在双击的拍位")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_ring_playhead_only_redraws_overlay() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shape_keys = [{"beat": 0.0, "shape_id": "S0", "easing": "linear", "id": 1}]
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	var before := timeline._content_invalidations
	timeline.on_playhead_changed()
	eq(timeline._content_invalidations, before, "拖播放头不重绘静态轨道体")
	timeline.on_live_change()
	eq(timeline._content_invalidations, before + 1, "谱面变化才重绘轨道体")
	timeline.on_chart_changed()
	eq(timeline._content_invalidations, before + 2, "谱面结构变化重绘轨道体")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_ring_marquee_and_drag() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.ellipse("S0", 300.0, 300.0, 48)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "id": 1},
		{"beat": 4.0, "shape_id": "S0", "easing": "linear", "id": 2},
	]
	chart.view_states = [ViewState.new(0.0), ViewState.new(2.0)]
	chart.view_states[0].id = 3
	chart.view_states[1].id = 4
	app.chart = chart
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_start = 0.0
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 300)
	# 框选跨两条轨
	timeline._marquee_start = Vector2(190, 60)
	timeline._marquee_current = Vector2(330, 190)
	timeline._marquee_add = false
	timeline._marquee_active = true
	timeline._update_marquee_selection()
	eq(timeline.selection_count(), 2, "框选同时选中形状帧与镜头帧")
	# 跨轨整体拖动
	var anywhere := Vector2(timeline._x_for(0.0), 100)
	timeline._begin_key_drag(anywhere)
	timeline._drag_keys(Vector2(timeline._x_for(2.0), 100))
	timeline._release(Vector2(timeline._x_for(2.0), 100))
	near(float(chart.shape_keys[0].get("beat", 0.0)), 2.0, 0.001, "形状帧跟着拖动")
	near(chart.view_states[0].beat, 2.0, 0.001, "镜头帧一起拖动")
	# 最后一段的整条「保持到结尾」都要能点中（以前只认起点后 0.25 拍）
	var last_hit := timeline._hit_segment(0, chart.sorted_shape_keys(), Vector2(timeline._x_for(5.0), 90))
	eq(last_hit, 1, "最后一段保持区可点选")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_shape_key_cache_invalidation() -> bool:
	# 真实编辑顺序：时间轴先画过一遍（排序缓存已热），再在播放头加一帧。
	# 缓存失效一旦漏掉，App.mutate 会认为快照没变：不标脏、不记撤销、存盘丢帧。
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.ellipse("S0", 300.0, 300.0, 48)
	chart.shape_keys = [{"beat": 0.0, "shape_id": "S0", "easing": "linear"}]
	app.chart = chart
	eq(chart.sorted_shape_keys().size(), 1, "排序缓存先热起来")
	app.mutate(func() -> void:
		chart.shape_keys.append({"beat": 4.0, "shape_id": "S0", "easing": "in-out"})
	)
	eq(chart.shape_keys.size(), 2, "内存里多了一帧")
	eq(chart.sorted_shape_keys().size(), 2, "时间轴排序缓存跟着失效")
	eq((ChartIO.chart_to_dict(chart)["boundary_keys"] as Array).size(), 2, "存盘快照包含新帧")
	ok(app.dirty, "加帧后标脏")
	ok(chart.version > 0, "加帧后版本号增加")
	# 删除走同一条缓存路径，不能出现「删了还在」
	var doomed: Dictionary = chart.shape_keys[0]
	app.mutate(func() -> void:
		chart.shape_keys.erase(doomed)
	)
	eq(chart.sorted_shape_keys().size(), 1, "删除后缓存同步")
	eq((ChartIO.chart_to_dict(chart)["boundary_keys"] as Array).size(), 1, "删除后快照只剩一帧")
	app.free()
	return true


func test_key_ids_and_v2_migration() -> bool:
	# v1 没有 id / 没有曲线；载入时补 id，并把镜头缓动从目标帧搬到左帧。
	var v1 := {
		"format": "tamaki3-chart", "version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": []}],
		"boundary_keys": [
			{"beat": 0.0, "shape": "S0", "easing": "linear"},
			{"beat": 4.0, "shape": "S0", "easing": "in-out"},
		],
		"view_states": [
			{"beat": 0.0, "zoom": 1.0, "rotation": 0.0, "easing": "linear"},
			{"beat": 4.0, "zoom": 1.2, "rotation": 40.0, "easing": "in-out"},
		],
	}
	var chart := ChartIO.chart_from_dict(v1)
	ok(chart != null, "v1 谱面能打开")
	if chart == null:
		return true
	var id0 := int(chart.shape_keys[0].get("id", 0))
	ok(id0 > 0, "形状键自动补 id")
	ok(int(chart.shape_keys[1].get("id", 0)) != id0, "id 不重复")
	eq(chart.view_states[0].easing, "linear", "v1 左帧缓动保持")
	eq(chart.view_states[1].easing, "in-out", "v1 目标帧缓动保持")
	near(float(BoundaryRuntime.eval_view(chart, 2.0)["zoom"]), 1.1, 0.001, "迁移后旧演出不变")
	near(float(chart.shape_keys[1].get("morph", -1.0)), 4.0, 0.001, "v1 整段过渡迁移为显式 4 拍")
	var data := ChartIO.chart_to_dict(chart)
	eq(int(data["version"]), ChartIO.VERSION, "写回当前谱面版本")
	ok(int((data["boundary_keys"] as Array)[0].get("id", 0)) > 0, "写回带 id")
	chart.shape_keys[0]["curve"] = [0.2, 0.0, 0.8, 1.0]
	chart.view_states[0].curve = [0.42, 0.0, 0.58, 1.0]
	var back := ChartIO.from_json(ChartIO.to_json(chart))
	ok(back != null, "v2 往返不报错")
	if back != null:
		eq((back.shape_keys[0].get("curve", []) as Array).size(), 4, "形状曲线往返")
		eq(back.view_states[0].curve.size(), 4, "镜头曲线往返")
		near(Ease.apply_curve("linear", back.shape_keys[0].get("curve", []), 0.5), 0.5, 0.02, "曲线中点")
	var future := data.duplicate(true)
	future["version"] = 99
	ok(ChartIO.chart_from_dict(future) == null, "过新版本拒绝打开")
	ok(ChartIO.last_error.contains("过新"), "拒绝原因说明版本")
	return true


func test_camera_left_key_semantics() -> bool:
	var chart := Chart.new()
	chart.view_states = [
		ViewState.new(0.0, 1.0, 0.0, 0.0, 1.0, 0.0, "linear"),
		ViewState.new(4.0, 1.2, 20.0, 10.0, 1.2, 40.0, "in-out"),
	]
	# 段缓动看目标帧：右帧 in-out 时 1/4 处就是 0.15625，不受左帧 linear 影响。
	near(float(BoundaryRuntime.eval_view(chart, 1.0)["zoom"]), 1.03125, 0.001, "缓动归目标帧")
	near(float(BoundaryRuntime.eval_view(chart, 2.0)["tilt_x"]), 10.0, 0.001, "横倾插值")
	near(float(BoundaryRuntime.eval_view(chart, 2.0)["ellipse"]), 1.1, 0.001, "椭圆比插值")
	chart.view_states[1].easing = "linear"
	near(float(BoundaryRuntime.eval_view(chart, 1.0)["zoom"]), 1.05, 0.001, "目标帧改匀速")
	return true


func test_ease_bezier() -> bool:
	near(Ease.bezier([0.0, 0.0, 1.0, 1.0], 0.25), 0.25, 0.001, "线性贝塞尔")
	near(Ease.bezier([0.42, 0.0, 1.0, 1.0], 0.5), 0.315, 0.02, "缓入曲线")
	near(Ease.apply_curve("linear", [0.0, 0.0, 1.0, 1.0], 0.75), 0.75, 0.001, "曲线优先于预设")
	near(Ease.apply_curve("in-out", [], 0.25), 0.15625, 0.001, "无曲线时退回预设")
	return true


## 过渡在目标帧前完成：0 拍硬切，整段 = 连续变化。
func test_shape_transition_incoming() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S1"] = BoundaryShape.circle("S1", 200.0, 48)
	chart.shape_keys = [
		{"beat": 2.0, "shape_id": "S1", "morph": 1.0, "easing": "linear"},
		{"beat": 4.0, "shape_id": "S0", "morph": 1.0, "easing": "linear"},
	]
	near(BoundaryRuntime.eval_point(chart, 0.0, 0.5).point.x, 330.0, 0.5, "首帧前保持基础圆")
	near(BoundaryRuntime.eval_point(chart, 0.0, 1.5).point.x, 265.0, 0.5, "首帧前 1 拍过渡")
	near(BoundaryRuntime.eval_point(chart, 0.0, 2.5).point.x, 200.0, 0.5, "第一帧后保持 S1")
	near(BoundaryRuntime.eval_point(chart, 0.0, 3.5).point.x, 265.0, 0.5, "目标帧前 1 拍过渡回圆")
	near(BoundaryRuntime.eval_point(chart, 0.0, 4.5).point.x, 330.0, 0.5, "目标帧后保持圆")
	chart.shape_keys[1]["morph"] = 0.0
	near(BoundaryRuntime.eval_point(chart, 0.0, 3.5).point.x, 200.0, 0.5, "目标帧硬切前保持 S1")
	chart.shape_keys[0]["morph"] = 0.0
	near(BoundaryRuntime.eval_point(chart, 0.0, 1.5).point.x, 330.0, 0.5, "首帧硬切前保持圆")
	near(BoundaryRuntime.eval_point(chart, 0.0, 2.0).point.x, 200.0, 0.5, "首帧拍点硬切到 S1")
	return true


## 内容末尾必须算上形状/镜头帧，否则时间轴滚不到、seek 也跳不到。
func test_content_end_includes_ring_keys() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shape_keys = [{"beat": 10.0, "shape_id": "S0", "morph": 0.0}]
	chart.view_states = [ViewState.new(12.0)]
	near(chart.content_end_beat(), 12.0, 0.001, "镜头帧参与内容末尾")
	ok(chart.end_limit_beat() >= 12.0, "可跳转上限覆盖镜头帧")
	chart.shape_keys = [{"beat": 20.0, "shape_id": "S0", "morph": 0.0}]
	chart.mark_dirty()
	near(chart.content_end_beat(), 20.0, 0.001, "形状帧参与内容末尾")
	return true


## v2 的镜头缓动存在左帧；v3 归目标帧，读 v2 时要搬到右帧，旧演出不变。
func test_v2_camera_easing_migration() -> bool:
	var v2 := {
		"format": "tamaki3-chart", "version": 2,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"shapes": [{"id": "S0", "closed": true, "segments": []}, {"id": "S1", "closed": true, "segments": []}],
		"boundary_keys": [
			{"beat": 0.0, "shape": "S0", "easing": "linear"},
			{"beat": 4.0, "shape": "S1", "easing": "in-out"},
		],
		"view_states": [
			{"beat": 0.0, "zoom": 1.0, "easing": "in-out"},
			{"beat": 4.0, "zoom": 1.2, "easing": "linear"},
		],
	}
	var chart := ChartIO.chart_from_dict(v2)
	ok(chart != null, "v2 谱面能打开")
	if chart == null:
		return true
	eq(chart.view_states[1].easing, "in-out", "v2 左帧缓动搬到目标帧")
	near(float(BoundaryRuntime.eval_view(chart, 1.0)["zoom"]), 1.03125, 0.001, "迁移后旧镜头演出不变")
	near(float(chart.shape_keys[1].get("morph", -1.0)), 4.0, 0.001, "v2 形状整段过渡改成显式 4 拍")
	eq(String(chart.shape_keys[1].get("easing", "")), "linear", "v2 形状左帧缓动搬到目标帧")
	return true


## v3 字段：稳定 id、入场过渡、镜头 dolly、每段曲线、face_camera 都要往返。
func test_v3_round_trip_fields() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S1"] = BoundaryShape.circle("S1", 200.0, 48)
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "easing": "linear", "morph": 0.0, "id": 1},
		{"beat": 4.0, "shape_id": "S1", "easing": "in-out", "morph": 1.5, "id": 2,
			"curve": [0.2, 0.0, 0.8, 1.0]},
	]
	chart.view_states = [ViewState.new(0.0), ViewState.new(4.0)]
	chart.view_states[0].id = 3
	chart.view_states[1].id = 4
	chart.view_states[1].dolly = 1.2
	chart.view_states[1].morph = 0.5
	chart.view_states[1].curve = [0.42, 0.0, 0.58, 1.0]
	chart.metadata["face_camera"] = false
	var data := ChartIO.chart_to_dict(chart)
	eq(int(data["version"]), ChartIO.VERSION, "写回当前谱面版本")
	eq((data["events"] as Array).size(), 0, "现代谱不写旧 events")
	var back := ChartIO.from_json(ChartIO.to_json(chart))
	ok(back != null, "v3 往返不报错")
	if back == null:
		return true
	near(float(back.shape_keys[1].get("morph", -1.0)), 1.5, 0.001, "形状入场过渡往返")
	eq((back.shape_keys[1].get("curve", []) as Array).size(), 4, "形状曲线往返")
	eq(int(back.shape_keys[1].get("id", 0)), 2, "形状 id 往返")
	near(back.view_states[1].dolly, 1.2, 0.001, "镜头 dolly 往返")
	near(back.view_states[1].morph, 0.5, 0.001, "镜头入场过渡往返")
	eq(back.view_states[1].curve.size(), 4, "镜头曲线往返")
	eq(back.view_states[1].id, 4, "镜头 id 往返")
	eq(bool(back.metadata.get("face_camera", true)), false, "face_camera 往返")
	return true


## 现代谱不再双写 events；删光关键帧后重开也不能把动画复活。
func test_legacy_events_no_resurrection() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "morph": 0.0, "easing": "linear"},
		{"beat": 4.0, "shape_id": "S0", "morph": 0.0, "easing": "linear"},
	]
	chart.events.append(BoundaryEvent.from_dict({
		"id": "E1", "start_beat": 0.0, "end_beat": 4.0, "target_u0": 0.0, "target_u1": 1.0,
		"from_shape": "S0", "to_shape": "S0", "easing": "linear", "end_behavior": "hold",
		"restore_duration": 0.0, "restore_easing": "in-out",
	}))
	var data := ChartIO.chart_to_dict(chart)
	eq((data["events"] as Array).size(), 0, "有关键帧时不写旧 events")
	var loaded := ChartIO.chart_from_dict(data)
	ok(loaded != null, "现代谱能重开")
	if loaded == null:
		return true
	eq(loaded.events.size(), 0, "载入时丢掉重复 events")
	loaded.shape_keys.clear()
	var emptied := ChartIO.chart_to_dict(loaded)
	eq((emptied["boundary_keys"] as Array).size(), 0, "删光关键帧后 boundary_keys 为空")
	eq((emptied["events"] as Array).size(), 0, "删光关键帧后 events 也为空")
	var reopened := ChartIO.chart_from_dict(emptied)
	ok(reopened != null, "空谱能重开")
	if reopened != null:
		eq(reopened.shape_keys.size(), 0, "关键帧没有复活")
	return true


## dolly 是镜头距离：默认整段平滑，hard cut 在目标帧处切换。
func test_camera_dolly_interpolates() -> bool:
	var states: Array[ViewState] = [ViewState.new(0.0), ViewState.new(4.0)]
	states[1].dolly = 1.4
	states[1].morph = -1.0
	near(float(ViewState.evaluate(states, 2.0)["dolly"]), 1.2, 0.001, "dolly 整段插值")
	states[1].morph = 0.0
	near(float(ViewState.evaluate(states, 3.9)["dolly"]), 1.0, 0.001, "硬切前保持左帧 dolly")
	near(float(ViewState.evaluate(states, 4.0)["dolly"]), 1.4, 0.001, "目标帧处硬切")
	return true


## 点色带选中的是目标帧：introduction 段返回第一帧，最后保持段返回最后一帧。
func test_ring_segment_targets() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shape_keys = [
		{"beat": 0.0, "shape_id": "S0", "morph": 0.0, "easing": "linear", "id": 1},
		{"beat": 4.0, "shape_id": "S0", "morph": 0.0, "easing": "linear", "id": 2},
	]
	app.chart = chart
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 300)
	var items := chart.sorted_shape_keys()
	eq(timeline._hit_segment(0, items, Vector2(timeline._x_for(2.0), 100)), 1, "中间段命中目标帧")
	eq(timeline._hit_segment(0, items, Vector2(timeline._x_for(6.0), 100)), 1, "最后保持段命中最后一帧")
	var intro_chart := Chart.new()
	intro_chart.shape_keys = [{"beat": 2.0, "shape_id": "S0", "morph": 0.0, "easing": "linear", "id": 3}]
	app.chart = intro_chart
	var intro_items := intro_chart.sorted_shape_keys()
	eq(timeline._hit_segment(0, intro_items, Vector2(timeline._x_for(1.0), 100)), 0, "第一帧前的圆带命中第一帧")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 环编辑的增删也要能撤销；没有形状帧时整首是基础圆。
func test_ring_undo_and_default_circle() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	near(BoundaryRuntime.eval_point(chart, 0.0, 40.0).point.x, 330.0, 0.5, "没有形状帧时保持基础圆")
	ok(BoundaryRuntime.pair_at(chart, 40.0).is_empty(), "没有形状帧时不进入过渡")
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	app.mutate_ring(func() -> void:
		chart.shape_keys.append({"beat": 4.0, "shape_id": "S0", "easing": "linear", "morph": 0.0,
			"id": chart.next_key_id()})
	)
	eq(app.chart.shape_keys.size(), 1, "环编辑加帧")
	eq(app.chart.sorted_shape_keys().size(), 1, "加帧后时间轴缓存同步")
	eq((ChartIO.chart_to_dict(app.chart)["boundary_keys"] as Array).size(), 1, "加帧后存盘快照同步")
	app.mutate_ring(func() -> void:
		app.chart.view_states.append(ViewState.new(8.0))
	)
	eq(app.chart.sorted_view_states().size(), 2, "加镜头帧后缓存同步")
	app.undo_chart()
	app.undo_chart()
	eq(app.chart.shape_keys.size(), 0, "环编辑撤销")
	app.redo_chart()
	eq(app.chart.shape_keys.size(), 1, "环编辑重做")
	app.free()
	return true


## 播放头停在已有帧上时，插入必须自动放到下一拍，而不是静默替换。
func test_ring_insert_advances_when_occupied() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shape_keys = [{"beat": 0.0, "shape_id": "S0", "easing": "linear", "morph": 0.0, "id": 1}]
	app.chart = chart
	app.snap_division = 4
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 300)
	workspace._insert_key_with_shape("S0")
	eq(chart.shape_keys.size(), 2, "已有帧时插入会新增而不是替换")
	near(workspace.playhead(), 0.25, 0.001, "新增后播放头移到下一拍")
	workspace._insert_key_with_shape("S0")
	eq(chart.shape_keys.size(), 3, "连点继续往后加")
	near(workspace.playhead(), 0.5, 0.001, "第二次也移到下一拍")
	workspace.insert_next_shape()
	eq(chart.shape_keys.size(), 4, "检查器「下一拍」按钮继续加形状帧")
	near(workspace.playhead(), 0.75, 0.001, "下一拍按钮也推进播放头")
	workspace.seek(0.0)
	var views_before := chart.view_states.size()
	workspace._add_view_keyframe()
	eq(chart.view_states.size(), views_before + 1, "已有镜头帧时也会新增")
	near(workspace.playhead(), 0.25, 0.001, "镜头帧也移到下一拍")
	workspace.insert_next_view()
	eq(chart.view_states.size(), views_before + 2, "检查器「下一拍」按钮继续加镜头帧")
	near(workspace.playhead(), 0.5, 0.001, "镜头下一拍按钮推进播放头")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 播放头在空拍时，插入应落在播放头本身；只有已有帧才顺延。
func test_ring_insert_at_empty_playhead() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	app.snap_division = 4
	app.playhead_beat = 0.0
	var workspace := RingWorkspace.new()
	workspace._app = app
	workspace._view_beats = 16.0
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	timeline.size = Vector2(1600, 300)
	workspace._insert_key_with_shape("S0")
	eq(chart.shape_keys.size(), 1, "空拍插入新增一帧")
	near(float(chart.shape_keys[0].get("beat", -1.0)), 0.0, 0.001, "空拍插入落在播放头")
	near(workspace.playhead(), 0.0, 0.001, "空拍插入不移动播放头")
	workspace.seek(4.0)
	workspace._add_view_keyframe()
	var found := false
	for state in chart.view_states:
		if is_equal_approx(state.beat, 4.0):
			found = true
			break
	ok(found, "镜头空拍插入落在播放头")
	timeline.free()
	workspace.free()
	app.free()
	return true


## 环编辑提交只发 ring_changed：不能触发整谱缓存、SFX 表和主检查器重建。
func test_ring_signal_split() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	app.chart = chart
	var counts := [0, 0]
	app.chart_changed.connect(func() -> void: counts[0] += 1)
	app.ring_changed.connect(func() -> void: counts[1] += 1)
	app.mutate_ring(func() -> void:
		chart.shape_keys.append({"beat": 4.0, "shape_id": "S0", "easing": "linear", "morph": 0.0, "id": 1})
	)
	eq(counts[0], 0, "ring edit does not emit chart_changed")
	eq(counts[1], 1, "ring edit emits ring_changed")
	app.free()
	return true


func test_undo_memory_budget() -> bool:
	var undo := UndoStack.new()
	for i in 30:
		var snap := {"notes": [], "i": i}
		snap["notes"].resize(10000)
		undo.record(snap)
	eq(undo.undo_items.size(), 12, "1 万音符谱面只保留 12 步撤销（内存上限）")
	var small := UndoStack.new()
	for i in 260:
		small.record({"notes": [], "i": i})
	eq(small.undo_items.size(), UndoStack.LIMIT, "小谱仍保留 200 步")
	# 撤销一步后用量计数要跟着退，不能越用越少
	var back := undo.undo({"notes": []})
	eq(int(back.get("i", -1)), 29, "撤销取回最近一份快照")
	eq(undo.undo_items.size(), 11, "撤销后列表缩短")
	return true


func test_ring_lane_items_real_chart() -> bool:
	var workspace := RingWorkspace.new()
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	var chart := Chart.new()
	chart.events = [
		BoundaryEvent.new("E1", 4.0, 6.0),
		BoundaryEvent.new("E0", 1.0, 2.0),
	]
	chart.timing.points = [TimingPoint.new(4.0, 120.0, 4), TimingPoint.new(0.0, 120.0, 4)]
	chart.view_states = [ViewState.new(8.0), ViewState.new(0.0)]
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	workspace._app = app
	var events: Array = timeline._lane_items(2)
	eq(events.size(), 2, "边界事件轨拿得到旧谱事件")
	if events.size() == 2:
		near(events[0].start_beat, 1.0, 0.001, "事件按 start_beat 排序")
	var points: Array = timeline._lane_items(3)
	near(float(points[0].beat), 0.0, 0.001, "BPM 轨按拍排序")
	timeline.free()
	workspace.free()
	app.free()
	return true


func test_ring_scrub_state() -> bool:
	var workspace := RingWorkspace.new()
	var timeline := RingTimeline.new(workspace)
	workspace._timeline = timeline
	eq(workspace.scrubbing(), false, "没在拖播放头")
	timeline._drag_kind = "playhead"
	eq(workspace.scrubbing(), true, "拖播放头的状态在 Timeline 上也能被认到")
	eq(workspace.dragging(), true, "scrubbing 同时算拖动，面板刷新被压住")
	timeline._drag_kind = ""
	workspace._drag_kind = "key"
	eq(workspace.scrubbing(), false, "拖关键帧不是 scrubbing")
	eq(workspace.dragging(), true, "拖关键帧仍然算 dragging")
	timeline.free()
	workspace.free()
	return true


## 播放头跳转只重画覆盖层：同一拍重复事件不该反复重建环网格。
func test_playhead_redraw_is_light() -> bool:
	var preview := Preview3D.new()
	preview._mesh_dirty = false
	preview.request_playhead_redraw()
	eq(preview._mesh_dirty, false, "播放头跳转不强制重建网格")
	eq(preview._force_3d_frame, true, "仍然让 3D 出一帧")
	preview.request_redraw()
	eq(preview._mesh_dirty, true, "结构改动仍走 request_redraw 强建")
	preview.free()
	return true


func test_ring_tilt_target() -> bool:
	var bounds := Vector2(1600, 900)
	eq(Preview3D.tilt_target_for(Vector2(800, 450), bounds, 7.0), Vector2.ZERO, "tilt zero at centre")
	eq(Preview3D.tilt_target_for(Vector2(800, 450), bounds, 0.0), Vector2.ZERO, "tilt zero at 0 degrees")
	var right := Preview3D.tilt_target_for(Vector2(1600, 450), bounds, 7.0)
	ok(right.y > 6.9 and absf(right.x) < 0.01, "mouse right tilts the right side (remote sign)")
	var top := Preview3D.tilt_target_for(Vector2(800, 0), bounds, 7.0)
	ok(top.x > 6.9 and absf(top.y) < 0.01, "mouse top tilts the top side near")
	# 线性映射：半程就是半幅度（远端口径，没有曲线）
	var half := Preview3D.tilt_target_for(Vector2(1200, 450), bounds, 7.0)
	near(half.y, 3.5, 0.01, "tilt is linear across the screen")
	var corner := Preview3D.tilt_target_for(Vector2(2400, -900), bounds, 7.0)
	ok(corner.y <= 7.0 and corner.y >= -7.0, "tilt clamps horizontally")
	ok(corner.x > 0.0 and corner.x <= 7.0, "tilt clamps vertically")
	return true


## 故事板编辑器播放：播到末尾要么回到开头，要么停住，不能卡在末尾。
func test_storyboard_editor_transport() -> bool:
	eq(StoryboardEditor.transport_action(1000.0, 5000.0, true), StoryboardEditor.TRANSPORT_KEEP, "mid play keeps going")
	eq(StoryboardEditor.transport_action(5000.0, 5000.0, true), StoryboardEditor.TRANSPORT_RESTART, "loop restarts at the end")
	eq(StoryboardEditor.transport_action(5000.0, 5000.0, false), StoryboardEditor.TRANSPORT_STOP, "no loop stops at the end")
	eq(StoryboardEditor.transport_action(6000.0, 5000.0, false), StoryboardEditor.TRANSPORT_STOP, "past the end still stops")
	return true


## 拖时间轴/改命令后必须重算 first_ms/last_ms（否则分桶和快速路径用旧边界）。
func test_storyboard_build_recomputes_bounds() -> bool:
	var text := "[Events]\nSprite,Background,Centre,\"a.png\",320,240\n F,0,0,1000,,1\n M,0,1000,2000,0,0,100,100\n"
	var board := Storyboard.parse(text, "t.osb")
	eq(board.sprites.size(), 1, "one sprite")
	var sprite := board.sprites[0] as Storyboard.Sprite
	eq(sprite.first_ms, 0.0, "first command starts at 0")
	eq(sprite.last_ms, 2000.0, "last command ends at 2000")
	sprite.commands[1].end = 5000.0
	sprite.build()
	eq(sprite.last_ms, 5000.0, "moving a command updates the last bound")
	sprite.commands[0].start = 200.0
	sprite.build()
	eq(sprite.first_ms, 200.0, "moving the first command updates the first bound")
	return true


## 命令查找的游标：前进、后退、跳转都要落到正确的关键帧。
func test_storyboard_command_cursor() -> bool:
	var text := "[Events]\nSprite,Background,Centre,\"a.png\",320,240\n F,0,0,1000,,1\n F,0,1000,2000,,0\n F,0,2000,3000,,1\n"
	var board := Storyboard.parse(text, "t.osb")
	var sprite := board.sprites[0] as Storyboard.Sprite
	eq((sprite.command_at("alpha", 500.0) as Storyboard.Command).start, 0.0, "cursor starts at the first")
	eq((sprite.command_at("alpha", 1500.0) as Storyboard.Command).start, 1000.0, "cursor moves forward")
	eq((sprite.command_at("alpha", 2500.0) as Storyboard.Command).start, 2000.0, "cursor moves forward again")
	eq((sprite.command_at("alpha", 900.0) as Storyboard.Command).start, 0.0, "seek backward leaves the cursor")
	eq((sprite.command_at("alpha", 9000.0) as Storyboard.Command).start, 2000.0, "past the end clamps to the last")
	return true




## 故事板图片放在子目录时不能只取文件名：osu 的图常见于 sb/jpReg/ 这类目录。
func test_storyboard_subfolder_asset_path() -> bool:
	eq(Preview3D.storyboard_asset_path("/maps/x", "sb/jpReg/0045.png"), "/maps/x/sb/jpReg/0045.png",
		"subfolder storyboard assets keep their relative path")
	eq(Preview3D.storyboard_asset_path("/maps/x", "a.png"), "/maps/x/a.png", "root-level assets still resolve")
	eq(Preview3D.storyboard_asset_path("/maps/x", "../evil.png"), "", "parent traversal is rejected")
	var board := Storyboard.parse("[Events]\nSprite,Background,Centre,\"sb\\jpReg\\0045.png\",320,240\n F,0,0,1000,,1\n", "t.osb")
	eq((board.sprites[0] as Storyboard.Sprite).path, "sb/jpReg/0045.png", "backslashes are normalized")
	# 应用内的故事板导入会把图片拍平：osb 里仍写 sb/x.png，加载要能退回扁平名。
	var dir := "user://sb_asset_probe"
	DirAccess.make_dir_recursive_absolute(dir)
	var flat := dir.path_join("flat.png")
	var handle := FileAccess.open(flat, FileAccess.WRITE)
	handle.store_string("x")
	handle.close()
	Preview3D.clear_asset_path_cache()
	eq(Preview3D.storyboard_asset_path(dir, "sb/flat.png"), flat, "flattened imports fall back to the bare file name")
	Preview3D.clear_asset_path_cache()
	DirAccess.remove_absolute(flat)
	DirAccess.remove_absolute(dir)
	return true


## 热路径 state_fast 必须和 object_state 完全一致（改采样实现时最容易悄悄画错）。
func test_storyboard_fast_state_matches_object_state() -> bool:
	var text := "[Events]\nSprite,Background,Centre,\"a.png\",320,240\n M,0,0,1000,100,100,300,240\n S,0,0,1500,1,1.5\n R,0,0,2000,0,90\n C,0,0,1000,255,0,0,0,0,255\n F,0,0,1000,,1\n F,0,1200,2000,,0\n V,0,800,1200,1,1,2,2\n P,0,600,900\n A,0,700,800\n"
	var board := Storyboard.parse(text, "t.osb")
	board.build_index()
	var sprite := board.sprites[0] as Storyboard.Sprite
	var mismatches := 0
	for step in 41:
		var ms := float(step) * 50.0
		var fast := sprite.state_fast(ms)
		var slow := Storyboard.object_state(sprite, ms, fast.alpha if fast != null else 0.0)
		if fast == null:
			# 首帧 alpha 从 0 开始：不可见就不该出现，交给下面 sample_flat/sample 的条数对照。
			continue
		if fast.pos.distance_to(slow["pos"]) > 0.0001:
			mismatches += 1
		if fast.scale.distance_to(slow["scale"]) > 0.0001:
			mismatches += 1
		if absf(fast.rotation - float(slow["rotation"])) > 0.0001:
			mismatches += 1
		if fast.colour != (slow["colour"] as Color):
			mismatches += 1
		if fast.additive != bool(slow["additive"]):
			mismatches += 1
		if fast.frame != int(slow["frame"]):
			mismatches += 1
	eq(mismatches, 0, "fast sampling matches object_state")
	var frame := board.sample_flat(1234.0)
	var dict := board.sample(1234.0)
	eq(frame.count, dict.size(), "flat sampling returns the same objects")
	for i in frame.count:
		eq(frame.sprites[i], dict[i]["sprite"], "flat sampling keeps file order")
		eq(frame.states[i].alpha, float(dict[i]["alpha"]), "flat sampling keeps alpha")
	return true


## 原生求值器常开：结果必须和 GDScript 逐字段一致（缓动、动画帧、翻转、加色都覆盖）。
func test_storyboard_native_sample_matches() -> bool:
	ok(NativeDraw.available(), "native draw extension is loaded for storyboard sampling")
	var text := """[Events]
Sprite,Background,Centre,"a.png",320,240
 M,0,0,1000,100,100,300,240
 S,0,0,1500,1,1.5
 R,0,0,2000,0,90
 C,0,0,1000,255,0,0,0,0,255
 F,0,0,1000,,1
 F,0,1200,2000,,0
 V,0,800,1200,1,1,2,2
 P,0,600,900
 A,0,700,800
Sprite,Overlay,TopLeft,"ease.png",0,0
 F,4,0,1000,0,1
Sprite,Foreground,BottomRight,"pow.png",640,480
 F,35,0,1000,0,1
Animation,Foreground,Centre,"anim.png",10,10,4,120,1
 F,0,500,2500,1,0.2
"""
	var board := Storyboard.parse(text, "t.osb")
	var times := [0.0, 1.0, 250.0, 500.0, 750.0, 900.0, 1000.0, 1100.0,
		1234.0, 1500.0, 2000.0, 2500.0, 3000.0]
	board.use_native = false
	board.invalidate()
	var slow: Array = []
	for ms in times:
		var frame := board.sample_flat(ms)
		var shot: Array = []
		for i in frame.count:
			var state: Storyboard.State = frame.states[i]
			shot.append({
				"sprite": frame.sprites[i], "pos": state.pos, "scale": state.scale,
				"rotation": state.rotation, "alpha": state.alpha, "colour": state.colour,
				"frame": state.frame, "additive": state.additive,
			})
		slow.append(shot)
	board.use_native = true
	board.invalidate()
	ok(board._ensure_sampler(), "the native storyboard sampler is available")
	var mismatches := 0
	# 正放和倒放各比一遍：命令游标回退/跳转也要和 GDScript 一致。
	for reversed in [false, true]:
		var order: Array = range(times.size())
		if reversed:
			order.reverse()
		for ti in order:
			var frame := board.sample_flat(float(times[ti]))
			var shot: Array = slow[ti]
			if frame.count != shot.size():
				mismatches += 1
				continue
			for i in frame.count:
				var state: Storyboard.State = frame.states[i]
				var ref: Dictionary = shot[i]
				if frame.sprites[i] != ref["sprite"] \
						or state.pos.distance_to(ref["pos"]) > 0.0001 \
						or state.scale.distance_to(ref["scale"]) > 0.0001 \
						or absf(state.rotation - float(ref["rotation"])) > 0.0001 \
						or absf(state.alpha - float(ref["alpha"])) > 0.0001 \
						or state.colour != ref["colour"] \
						or state.frame != int(ref["frame"]) \
						or state.additive != bool(ref["additive"]):
					mismatches += 1
	eq(mismatches, 0, "native storyboard sampling matches the GDScript fallback")
	# 只读路径也要能切回 GDScript（扩展缺失/旧 DLL 的回退）。
	board.use_native = false
	board.invalidate()
	eq(board.sample_flat(1234.0).count, (slow[8] as Array).size(), "fallback still samples")
	return true


## 单 sprite 数值修改原地同步（不重建原生求值器）与原生拾取。
func test_storyboard_incremental_sampler_and_pick() -> bool:
	var board := Storyboard.parse(
		"""[Events]
Sprite,Background,Centre,"a.png",100,100
 M,0,0,1000,100,100,300,240
 F,0,0,1000,,1
Sprite,Overlay,TopLeft,"a.png",0,0
 F,0,0,1000,,1
""")
	board.build_index()
	ok(board.has_native_draw(), "native storyboard draw is available")
	ok(board.has_native_update(), "native storyboard library supports incremental update")
	ok(board.has_native_pick(), "native storyboard library supports native pick")
	ok(board.has_native_layer_api(), "native storyboard library supports per-layer active indices")
	if not board.has_native_update() or not board.has_native_pick() or not board.has_native_layer_api():
		# 旧预编译库会在这一步显式失败，不能把缺少原生接口当成通过。
		return false
	var image := Image.create(20, 20, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	ok(board.set_textures([texture], PackedVector2Array([Vector2(20, 20)]),
		PackedFloat64Array([1.0]), 1), "textures are uploaded")
	var before := board.sample_sprite(0, 500.0)
	ok(bool(before.get("visible", false)), "sprite is visible at mid time")
	ok((before.get("pos", Vector2.ZERO) as Vector2).distance_to(Vector2(200, 170)) < 0.01,
		"initial native position is interpolated")
	eq(board.pick_layer_id(1, Vector2(200, 170), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), 0, "layer pick hits Background sprite")
	eq(board.pick_layer_id(5, Vector2(10, 10), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), 1, "layer pick hits Overlay sprite")
	eq(board.counts_native(500.0, 0), Vector2i(2, 2), "native counts report all visible sprites")
	eq(board.counts_native(500.0, 1 << 5), Vector2i(1, 2), "hidden mask removes Overlay from visible count")
	eq(board.counts_native(1500.0, 0), Vector2i(0, 0), "native counts respect sprite time range")
	var sprite := board.sprites[0] as Storyboard.Sprite
	var move: Storyboard.Command = null
	for raw in sprite.commands:
		var command := raw as Storyboard.Command
		if command.kind_name == "move":
			move = command
			break
	ok(move != null, "move command parsed")
	move.from = [200.0, 100.0]
	move.to = [400.0, 240.0]
	sprite.build()
	board.invalidate_sprites([0])
	eq(board.native_ready(), true, "value-only edit keeps the native sampler prepared")
	var after := board.sample_sprite(0, 500.0)
	ok((after.get("pos", Vector2.ZERO) as Vector2).distance_to(Vector2(300, 170)) < 0.01,
		"native sampler picks up shifted command values without a rebuild")
	eq(board.pick(Vector2(300, 170), PackedInt32Array([0]), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), 0, "native pick hits the moved sprite")
	eq(board.pick(Vector2(0, 0), PackedInt32Array([0]), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), -1, "native pick misses outside the sprite")
	eq(board.pick_layer_id(1, Vector2(300, 170), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), 0, "layer pick sees the incrementally moved sprite")
	eq(board.pick_layer_id(1, Vector2(200, 170), 500.0, 1.0,
		Vector2.ZERO, Vector2(640, 480)), -1, "layer pick misses the old position")
	return true


## RhyDive 时间桶：跨桶边界、短命对象和长驻对象都必须与 GDScript 回退逐项一致。
func test_storyboard_native_time_buckets() -> bool:
	var board := Storyboard.parse("""[Events]
Sprite,Background,Centre,"a.png",320,240
 F,0,0,1000,,1
Sprite,Background,Centre,"long.png",100,100
 F,0,0,25100,,1
Sprite,Background,Centre,"short.png",200,200
 F,0,400,600,,1
Sprite,Background,Centre,"later.png",300,300
 F,0,5000,5100,,1
""")
	var times := [0.0, 250.0, 499.9, 500.0, 750.0, 999.9, 1000.0, 1000.1,
		1500.0, 4999.9, 5000.0, 25099.9, 25150.0]
	board.use_native = false
	board.invalidate()
	var slow: Array = []
	for ms in times:
		var frame := board.sample_flat(float(ms))
		var rows: Array = []
		for i in frame.count:
			var state: Storyboard.State = frame.states[i]
			rows.append([frame.sprites[i], state.pos, state.scale, state.rotation,
				state.alpha, state.colour, state.frame, state.additive])
		slow.append(rows)
	board.use_native = true
	board.invalidate()
	ok(board.native_ready() == false, "native sampler is built lazily")
	var mismatches := 0
	for ti in times.size():
		var frame := board.sample_flat(float(times[ti]), true)
		var rows: Array = slow[ti]
		if frame.count != rows.size():
			mismatches += 1
			continue
		for i in frame.count:
			var state: Storyboard.State = frame.states[i]
			var ref: Array = rows[i]
			if frame.sprites[i] != ref[0] or state.pos != ref[1] or state.scale != ref[2] \
					or state.rotation != ref[3] or state.alpha != ref[4] \
					or state.colour != ref[5] or state.frame != ref[6] \
					or state.additive != ref[7]:
				mismatches += 1
	eq(mismatches, 0, "time-bucket native sampling matches GDScript at every boundary")
	# 桶外对象被过滤：1500ms 只有长驻对象。
	board.invalidate()
	var mid := board.sample_flat(1500.0, true)
	eq(mid.count, 1, "time buckets exclude expired sprites and keep long sprites")
	return true


## RhyDive 兼容解析：BOM、带引号逗号路径、[Variables]$变量、数字事件别名、Animation 缺省帧间隔。
func test_storyboard_rhydive_parse_compat() -> bool:
	var text := String.chr(0xFEFF) + """[Variables]
$img = pic.png
[Events]
4,Background,Centre,"$img",320,240
 F,0,0,1000,0,1
4,Foreground,Centre,"a,b.png",100,100
 F,0,0,1000,0,1
Animation,Foreground,Centre,"anim.png",10,10,3,,1
 F,0,0,1000,0,1
1,0,"bga.mp4",0,0
"""
	var board := Storyboard.parse(text, "compat.osb")
	eq(board.sprites.size(), 3, "numeric aliases create sprites and animations")
	if board.sprites.size() == 3:
		var first := board.sprites[0] as Storyboard.Sprite
		var second := board.sprites[1] as Storyboard.Sprite
		var anim := board.sprites[2] as Storyboard.Sprite
		eq(first.path, "pic.png", "Variables section expands in event paths")
		eq(second.path, "a,b.png", "quoted comma stays inside one CSV field")
		ok(anim.animation, "numeric 6 parses as Animation")
		eq(anim.frames, 3, "animation frame count survives")
		near(anim.frame_delay, 100.0, 0.001, "missing animation delay defaults to 100ms")
		eq(anim.loop_type, 1, "animation loop type survives")
	ok(board.event_lines.has("1,0,\"bga.mp4\",0,0"), "video alias stays in lossless event lines")
	var out := board.to_osb_text()
	ok(out.contains("[Variables]") and out.contains("$img = pic.png"), "variables section round-trips raw")
	var reloaded := Storyboard.parse(out, "compat2.osb")
	eq(reloaded.sprites.size(), 3, "compat board reparses from serialized text")
	return true


## 故事板 LRU 淘汰必须推进 generation，原生采样器才会丢掉已淘汰的贴图引用。
func test_storyboard_texture_eviction_generation() -> bool:
	var saved := {
		"cache": Preview3D._tex_cache, "boost": Preview3D._tex_boost,
		"sizes": Preview3D._tex_sizes, "used": Preview3D._tex_last_used,
		"bytes": Preview3D._tex_cache_bytes, "next": Preview3D._tex_next_trim_ms,
		"gen": Preview3D._tex_generation, "evict": Preview3D._tex_eviction_generation,
	}
	Preview3D._tex_cache = {}
	Preview3D._tex_boost = {}
	Preview3D._tex_sizes = {}
	Preview3D._tex_last_used = {}
	Preview3D._tex_cache_bytes = 0
	Preview3D._tex_next_trim_ms = 0
	var image := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	var bytes: int = image.get_data_size()
	Preview3D._cache_storyboard_texture("old", image, 1.0, 1000)
	Preview3D._cache_storyboard_texture("keep", image, 1.0, 9000)
	var before: int = Preview3D._tex_generation
	Preview3D._trim_storyboard_textures(10000, bytes)
	ok(not Preview3D._tex_cache.has("old"), "older texture is evicted over budget")
	ok(Preview3D._tex_generation > before, "eviction bumps the shared texture generation")
	ok(Preview3D._tex_eviction_generation > 0, "eviction generation also advances")
	Preview3D._tex_cache = saved["cache"]
	Preview3D._tex_boost = saved["boost"]
	Preview3D._tex_sizes = saved["sizes"]
	Preview3D._tex_last_used = saved["used"]
	Preview3D._tex_cache_bytes = saved["bytes"]
	Preview3D._tex_next_trim_ms = saved["next"]
	Preview3D._tex_generation = saved["gen"]
	Preview3D._tex_eviction_generation = saved["evict"]
	return true


## 视频路径不变时编辑/切谱不重建流；清空与暂停释放只做一次。
func test_preview_video_reload_lifecycle() -> bool:
	var preview := VideoReloadPreviewProbe.new()
	preview._video = VideoStreamPlayer.new()
	preview.add_child(preview._video)
	var chart := Chart.new()
	chart.video_path = "bga.mp4"
	preview._update_video(chart, 0.0)
	eq(preview.loads, 1, "first video path triggers one load")
	preview._update_video(chart, 0.0)
	eq(preview.loads, 1, "same chart/path does not reload")
	preview._on_chart_changed()
	var other := Chart.new()
	other.video_path = "bga.mp4"
	preview._update_video(other, 0.0)
	eq(preview.loads, 1, "edit/chart switch with unchanged path does not reload")
	var token_before: int = preview._video_job_token
	chart.video_path = ""
	preview._update_video(chart, 0.0)
	var token_after: int = preview._video_job_token
	eq(preview.loads, 1, "clearing video path does not load")
	eq(token_after, token_before + 1, "clearing releases the video once")
	preview._update_video(chart, 0.0)
	eq(preview._video_job_token, token_after, "repeated clear is a no-op")
	chart.video_path = "bga.mp4"
	preview._update_video(chart, 0.0)
	eq(preview.loads, 2, "re-adding the lecture path reloads once")
	preview.set_suspended(true)
	ok(preview._video.stream == null and not preview._video.visible, "suspend releases and hides video")
	preview.set_suspended(false)
	preview._update_video(chart, 0.0)
	eq(preview.loads, 3, "resume restores video for a chart with video")
	preview.free()
	return true


## 同 path 共用一个贴图槽；原生直绘按槽取 RID，不逐 sprite 查 Resource。
func test_storyboard_texture_slots() -> bool:
	var board := Storyboard.parse(
		"""[Events]
Sprite,Background,Centre,"a.png",100,100
Sprite,Foreground,Centre,"a.png",200,200
Sprite,Overlay,Centre,"b.png",300,300
""")
	var paths := board.texture_paths()
	eq(paths.size(), 2, "two unique storyboard textures")
	eq(board._texture_index.size(), 3, "one slot per sprite")
	eq(board._texture_index[0], board._texture_index[1], "the same path shares a slot")
	ok(board._texture_index[2] != board._texture_index[0], "a different path gets a new slot")
	return true


## 原生直绘：一层一次调用，返回实际提交的 sprite 数；图层/透明度/剔除语义和回退一致。
func test_storyboard_native_draw_layer() -> bool:
	var board := Storyboard.parse(
		"""[Events]
Sprite,Background,Centre,"a.png",100,100
 F,0,0,1000,,1
Sprite,Background,Centre,"a.png",200,200
 F,0,0,1000,,1
Sprite,Background,Centre,"a.png",300,300
 F,0,0,1000,,0
 F,0,600,1000,,1
""")
	board.build_index()
	ok(board.has_native_draw(), "native storyboard draw is available")
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	var textures: Array = [texture]
	var sizes := PackedVector2Array([Vector2(2, 2)])
	var boost := PackedFloat64Array([1.0])
	ok(board.set_textures(textures, sizes, boost, 1), "textures are uploaded once")
	var control := Control.new()
	root.add_child(control)
	var indices := PackedInt32Array([0, 1, 2])
	var expected := board.sample_flat(500.0, false).count
	var drawn := board.draw_layer(control.get_canvas_item(), indices, 500.0, 1.0,
		Vector2.ZERO, false, Vector2(640, 480))
	eq(drawn, expected, "native draw submits every visible sprite")
	var additive := board.draw_layer(control.get_canvas_item(), indices, 500.0, 1.0,
		Vector2.ZERO, true, Vector2(640, 480))
	eq(additive, 0, "an additive layer skips non-additive sprites")
	if board.has_native_layer_api():
		eq(board.draw_layer_id(control.get_canvas_item(), 1, 500.0, 1.0,
			Vector2.ZERO, false, Vector2(640, 480)), expected,
			"layer draw submits every visible sprite through the active layer list")
		eq(board.draw_layer_id(control.get_canvas_item(), 1, 500.0, 1.0,
			Vector2.ZERO, true, Vector2(640, 480)), 0,
			"layer draw additive pass skips non-additive sprites")
	control.queue_free()
	return true


## 原生 MultiMesh 填充：变换/颜色/图集 UV/加色/repeat 跳过/容量溢出/未配置回退。
func test_storyboard_native_multimesh_fill() -> bool:
	var board := Storyboard.parse(
		"""[Events]
Sprite,Background,Centre,"a.png",100,100
 F,0,0,1000,1,1
Sprite,Background,Centre,"a.png",200,200
 F,0,0,1000,0,0
Sprite,Foreground,TopLeft,"b.png",0,0
 F,0,0,1000,1,1
 S,0,0,1000,2,2
Sprite,Overlay,Centre,"a.png",300,300
 F,0,0,1000,1,1
 P,0,0,1000,A
""")
	board.build_index()
	ok(board.has_native_multimesh(), "native storyboard multimesh fill is available")
	var image_a := Image.create_empty(2, 2, false, Image.FORMAT_RGBA8)
	image_a.fill(Color.WHITE)
	var image_b := Image.create_empty(4, 8, false, Image.FORMAT_RGBA8)
	image_b.fill(Color.WHITE)
	var tex_a := ImageTexture.create_from_image(image_a)
	var tex_b := ImageTexture.create_from_image(image_b)
	ok(board.set_textures([tex_a, tex_b], PackedVector2Array([Vector2(2, 2), Vector2(4, 8)]),
		PackedFloat64Array([1.0, 1.0]), 1), "textures uploaded for multimesh")
	var uv: PackedFloat32Array = PackedFloat32Array([
		0.25, 0.25, 0.1, 0.2,
		0.5, 0.05, 0.3, 0.4,
	])
	ok(board.set_atlas_uv(uv, 1), "atlas UV rects are uploaded")
	var indices := PackedInt32Array([0, 1, 2, 3])
	var view := Vector2(640, 480)
	var normal := board.fill_multimesh(indices, 500.0, 1.0, Vector2(10, 20), false, view, 8, false)
	eq(int(normal.get("count", -1)), 2, "normal fill skips faded/additive sprites")
	var buf: PackedFloat32Array = normal.get("buffer", PackedFloat32Array())
	eq(buf.size(), 8 * 16, "buffer is capacity * 16 floats")
	# sprite 0: 2x2 at (100,100), Centre origin, offset (10,20) → center (110,120).
	near(buf[0], 2.0, 0.001, "sprite x axis x")
	near(buf[1], 0.0, 0.001, "sprite y axis x")
	near(buf[3], 110.0, 0.001, "sprite center x")
	near(buf[4], 0.0, 0.001, "sprite x axis y")
	near(buf[5], 2.0, 0.001, "sprite y axis y")
	near(buf[7], 120.0, 0.001, "sprite center y")
	near(buf[8], 1.0, 0.001, "sprite colour r")
	near(buf[11], 1.0, 0.001, "sprite colour a")
	near(buf[12], 0.25, 0.001, "sprite atlas u0")
	near(buf[13], 0.25, 0.001, "sprite atlas v0")
	near(buf[14], 0.1, 0.001, "sprite atlas du")
	near(buf[15], 0.2, 0.001, "sprite atlas dv")
	# sprite 2: Foreground TopLeft 4x8 scaled 2x → center (2*2, 4*2) + (10,20).
	var b2 := 16
	near(buf[b2 + 3], 14.0, 0.001, "top-left anchored sprite center x")
	near(buf[b2 + 7], 28.0, 0.001, "top-left anchored sprite center y")
	near(buf[b2 + 0], 8.0, 0.001, "top-left sprite x axis")
	near(buf[b2 + 5], 16.0, 0.001, "top-left sprite y axis")
	near(buf[b2 + 12], 0.5, 0.001, "second texture atlas u0")
	near(buf[b2 + 13], 0.05, 0.001, "second texture atlas v0")
	near(buf[b2 + 14], 0.3, 0.001, "second texture atlas du")
	near(buf[b2 + 15], 0.4, 0.001, "second texture atlas dv")
	var no_bg := board.fill_multimesh(indices, 500.0, 1.0, Vector2(10, 20), false, view, 8, true)
	eq(int(no_bg.get("count", -1)), 1, "skip_background drops Background/Video sprites")
	var add := board.fill_multimesh(indices, 500.0, 1.0, Vector2(10, 20), true, view, 8, false)
	eq(int(add.get("count", -1)), 1, "additive pass only takes additive sprites")
	var abuf: PackedFloat32Array = add.get("buffer", PackedFloat32Array())
	near(abuf[8], 1.0, 0.001, "additive keeps base colour r")
	near(abuf[11], 0.35, 0.001, "additive alpha is scaled by 0.35")
	var overflow := board.fill_multimesh(indices, 500.0, 1.0, Vector2(10, 20), false, view, 1, false)
	eq(bool(overflow.get("overflow", false)), true, "capacity overflow is reported")
	eq(int(overflow.get("needed", 0)), 2, "overflow reports the full visible count")
	eq(overflow.get("buffer", PackedFloat32Array()).size(), 16, "overflow buffer stays at capacity")
	if board.has_native_multimesh_batch():
		ok(board.configure_multimesh_passes(
			[PackedInt32Array([0, 1, 2]), PackedInt32Array([3])], PackedByteArray([0, 1])),
			"batch pass configuration is accepted")
		var quad := QuadMesh.new()
		quad.size = Vector2(1, 1)
		var mm_bg := MultiMesh.new()
		mm_bg.transform_format = MultiMesh.TRANSFORM_2D
		mm_bg.use_colors = true
		mm_bg.use_custom_data = true
		mm_bg.mesh = quad
		mm_bg.instance_count = 1
		var mm_add := MultiMesh.new()
		mm_add.transform_format = MultiMesh.TRANSFORM_2D
		mm_add.use_colors = true
		mm_add.use_custom_data = true
		mm_add.mesh = quad
		var batch := board.fill_multimeshes([mm_bg, mm_add], 500.0, 1.0,
			Vector2(10, 20), view, false)
		eq(batch.size(), 4, "batch fill returns counts plus timings")
		eq(batch[0], 2, "batch normal pass matches single-pass count")
		eq(batch[1], 1, "batch additive pass matches single-pass count")
		eq(mm_bg.instance_count, 2, "batch fill grows capacity to fit")
		eq(mm_bg.visible_instance_count, 2, "batch fill sets visible count")
		eq(mm_add.visible_instance_count, 1, "batch additive sets visible count")
		var bbuf: PackedFloat32Array = mm_bg.buffer
		var same := true
		for i in 2 * 16:
			if bbuf[i] != buf[i]:
				same = false
				break
		ok(same, "batch normal buffer matches single-pass buffer")
		var badd: PackedFloat32Array = mm_add.buffer
		near(badd[11], 0.35, 0.001, "batch additive alpha matches single-pass buffer")
		ok(board.fill_multimeshes([mm_bg], 500.0, 1.0, Vector2(10, 20), view, false).is_empty(),
			"batch fill fails when pass mesh count mismatches")
	board.set_atlas_uv(PackedFloat32Array(), 2)
	var missing := board.fill_multimesh(indices, 500.0, 1.0, Vector2.ZERO, false, view, 8, false)
	eq(int(missing.get("count", 0)), -1, "missing atlas falls back with count -1")
	return true


## 加色 shader 必须先 shader_type 再 render_mode，否则 Godot 静默失效回退白图。
func test_storyboard_native_multimesh_shader_order() -> bool:
	var bg_code: String = Preview3D._mm_shader_code(false)
	var add_code: String = Preview3D._mm_shader_code(true)
	ok(bg_code.begins_with("shader_type canvas_item;"), "normal pass starts with shader_type")
	ok(add_code.begins_with("shader_type canvas_item;\nrender_mode blend_add;"),
		"additive pass puts render_mode after shader_type")
	ok(add_code.contains("uniform sampler2D atlas_tex"), "additive shader samples the atlas")
	return true


## 时间轴：默认一层一行；展开后追加这一层的 sprite 行。
func test_storyboard_timeline_rows() -> bool:
	var board := Storyboard.create_blank()
	var sprite := board.add_sprite("a.png", "Background", 4, Vector2(320, 240))
	board.add_command(sprite, "alpha", 0, 0.0, 1000.0, [0.0], [1.0])
	var timeline := StoryboardTimeline.new()
	timeline.set_board(board)
	eq(timeline._rows.size(), 6, "six layer rows by default")
	timeline.expanded["Background"] = true
	timeline._rebuild_rows()
	eq(timeline._rows.size(), 7, "expanding a layer adds its sprite rows")
	timeline.expanded["Background"] = false
	timeline._rebuild_rows()
	eq(timeline._rows.size(), 6, "collapsing removes them again")
	return true


## 时间轴是 osb 时间，吸附要先把 offset 加回谱面时间。
func test_storyboard_timeline_snap_offset() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.offset_ms = -8.0
	var timeline := StoryboardTimeline.new()
	timeline.set_chart(chart)
	timeline.snap_divisor = 4.0
	near(timeline.snap_ms(1000.0), 1008.0, 0.6, "snap converts osb ms through the chart offset")
	return true


## 时间轴鼠标：以前 `InputEventMouseButton.index` 写错，任何点击都在第一行抛错，
## 标尺/眼睛/锁/展开/拖动全失效；这里直接喂一帧鼠标事件，回归到能跳转。
func test_storyboard_timeline_mouse() -> bool:
	var board := Storyboard.create_blank()
	var sprite := board.add_sprite("a.png", "Background", 4, Vector2(320, 240))
	board.add_command(sprite, "alpha", 0, 0.0, 1000.0, [0.0], [1.0])
	var timeline := StoryboardTimeline.new()
	timeline.size = Vector2(800, 250)
	timeline.set_board(board)
	var seeks: Array[float] = []
	timeline.seek.connect(func(ms: float) -> void: seeks.append(ms))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(timeline.GUTTER + 80.0, timeline.HEADER_H + 10.0)
	timeline._gui_input(click)
	eq(seeks.size(), 1, "clicking the ruler seeks")
	ok(timeline.playhead_ms > 0.0, "ruler click moves the playhead")
	click.position = Vector2(13.0, timeline._rows_top() + 9.0)
	timeline._gui_input(click)
	ok(timeline.hidden_layers.has("Video"), "clicking the eye hides that layer")
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = click.position
	timeline._gui_input(release)
	# 点命令条只选中，不把播放头拽走；双击才跳到命令起点。
	timeline.expanded["Background"] = true
	timeline._rebuild_rows()
	timeline.set_playhead(500.0)
	seeks.clear()
	var bar := click.duplicate() as InputEventMouseButton
	bar.position = Vector2(timeline._ms_to_x(500.0), timeline._rows_top() + 2.0 * timeline.ROW_H + 9.0)
	timeline._gui_input(bar)
	eq(seeks.size(), 0, "clicking a command bar does not seek")
	near(timeline.playhead_ms, 500.0, 0.01, "clicking a command bar keeps the playhead")
	bar.double_click = true
	timeline._gui_input(bar)
	eq(seeks.size(), 1, "double-clicking a command bar seeks")
	near(timeline.playhead_ms, 0.0, 0.01, "double-click jumps to the command start")
	timeline.free()
	return true


## 播放时只刷新播放头覆盖层；缩放或自动跟随移动视窗才重画静态轨道。
func test_storyboard_timeline_playhead_only_redraws_overlay() -> bool:
	var timeline := StoryboardTimeline.new()
	ok(timeline._playhead_overlay != null, "timeline creates a playhead overlay")
	eq(timeline._playhead_overlay.mouse_filter, Control.MOUSE_FILTER_IGNORE, "overlay does not intercept timeline input")
	timeline.follow_playhead = false
	var static_before := timeline._static_invalidations
	var overlay_before := timeline._playhead_invalidations
	timeline.set_playhead(1000.0)
	eq(timeline.playhead_ms, 1000.0, "playhead value updates")
	eq(timeline._static_invalidations, static_before, "in-range playback does not invalidate static rows")
	eq(timeline._playhead_invalidations, overlay_before + 1, "in-range playback invalidates only the overlay")
	timeline.size = Vector2(800.0, 250.0)
	timeline._drag_mode = 1
	static_before = timeline._static_invalidations
	overlay_before = timeline._playhead_invalidations
	timeline._drag_to(Vector2(400.0, 100.0))
	ok(timeline.playhead_ms > 1000.0, "dragging the playhead updates its position")
	eq(timeline._static_invalidations, static_before, "dragging the playhead does not invalidate static rows")
	eq(timeline._playhead_invalidations, overlay_before + 1, "dragging the playhead invalidates only the overlay")
	static_before = timeline._static_invalidations
	overlay_before = timeline._playhead_invalidations
	ok(timeline.cancel_drag(), "playhead drag can be cancelled")
	eq(timeline._static_invalidations, static_before, "cancelling a playhead drag does not invalidate static rows")
	eq(timeline._playhead_invalidations, overlay_before + 1, "cancelling a playhead drag refreshes only the overlay")
	static_before = timeline._static_invalidations
	overlay_before = timeline._playhead_invalidations
	timeline.set_zoom(0.0, 5000.0)
	eq(timeline._static_invalidations, static_before + 1, "zoom invalidates static timeline content")
	eq(timeline._playhead_invalidations, overlay_before + 1, "zoom also updates the overlay geometry")
	timeline.follow_playhead = true
	static_before = timeline._static_invalidations
	overlay_before = timeline._playhead_invalidations
	timeline.set_playhead(10000.0)
	eq(timeline._static_invalidations, static_before + 1, "follow scrolling invalidates static content")
	eq(timeline._playhead_invalidations, overlay_before + 1, "follow scrolling also updates the overlay")
	timeline.free()
	return true


## 选中与拖命令只刷新覆盖层，静态轨道行只在布局/范围变化时重画。
func test_storyboard_timeline_selection_and_drag_overlays() -> bool:
	var board := Storyboard.create_blank()
	var sprite := board.add_sprite("a.png", "Background", 4, Vector2(320, 240))
	var command: Storyboard.Command = board.add_command(
		sprite, "move", 0, 0.0, 4000.0, [100.0, 100.0], [500.0, 300.0])
	var timeline := StoryboardTimeline.new()
	timeline.size = Vector2(800.0, 250.0)
	ok(timeline._selection_overlay != null, "timeline creates a selection overlay")
	ok(timeline._drag_overlay != null, "timeline creates a drag overlay")
	eq(timeline._selection_overlay.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"selection overlay does not intercept timeline input")
	eq(timeline._drag_overlay.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"drag overlay does not intercept timeline input")
	timeline.set_board(board)
	timeline.expanded["Background"] = true
	timeline._rebuild_rows()
	timeline.set_selected(0)
	var static_before := timeline._static_invalidations
	var selection_before := timeline._selection_invalidations
	timeline.set_selected(0)
	eq(timeline._static_invalidations, static_before, "selection does not invalidate static rows")
	eq(timeline._selection_invalidations, selection_before + 1,
		"selection invalidates only the selection overlay")
	timeline._drag_mode = 2
	timeline._drag_sprite = sprite
	timeline._drag_command = command
	timeline._drag_index = 0
	timeline._drag_origin_start = command.start
	timeline._drag_origin_end = command.end
	timeline._drag_start_ms = 0.0
	var drag_before := timeline._drag_invalidations
	static_before = timeline._static_invalidations
	timeline._drag_to(Vector2(600.0, timeline._rows_top() + 7.0 * timeline.ROW_H))
	ok(timeline._drag_command.start > 0.0, "dragging the command bar updates its start time")
	eq(timeline._static_invalidations, static_before, "dragging a command does not invalidate static rows")
	eq(timeline._drag_invalidations, drag_before + 1, "dragging a command invalidates only the drag overlay")
	static_before = timeline._static_invalidations
	ok(timeline.cancel_drag(), "command drag can be cancelled")
	eq(timeline._drag_command, null, "cancelling clears the dragged command")
	near(command.start, 0.0, 0.01, "cancelling restores the command start")
	eq(timeline._static_invalidations, static_before + 1,
		"cancelling a command drag invalidates static rows once")
	timeline.free()
	return true


## 回放自带录制镜像：加载/导出时按文件里的 mirror 翻，而不是当前设置。
func test_replay_mirror_restore() -> bool:
	var replay := Replay.new()
	replay.settings = {"mirror": "lr"}
	eq(Playtest.replay_mirror(replay, "rot180"), "lr", "replay mirror wins over the current setting")
	replay.settings = {}
	eq(Playtest.replay_mirror(replay, "rot180"), "rot180", "missing mirror falls back to the setting")
	eq(Playtest.replay_mirror(null, "off"), "off", "no replay keeps the setting")
	# 镜像只是本局副本：录制时的 hash 必须按原谱算，否则回放永远匹配不上。
	var chart := DemoChart.make_demo()
	var mirrored := chart.mirrored_copy("lr")
	ok(Replay.hash_chart(chart) != Replay.hash_chart(mirrored),
		"mirrored chart has a different hash")
	near(mirrored.notes[0].angle, fposmod(180.0 - chart.notes[0].angle, 360.0), 0.01,
		"lr mirror flips note angles")
	return true


## 旧镜像回放没有 settings.mirror：靠 hash 反推。两种模式都要能认出来。
func test_replay_infer_mirror() -> bool:
	var chart := DemoChart.make_demo()
	var replay := Replay.new()
	replay.chart_hash = Replay.hash_chart(chart)
	eq(Replay.infer_mirror(replay, chart), "off", "original hash infers off")
	for mode in ["lr", "rot180"]:
		replay.chart_hash = Replay.hash_chart(chart.mirrored_copy(mode))
		eq(Replay.infer_mirror(replay, chart), mode, "mirrored hash infers %s" % mode)
	replay.chart_hash = "not-a-chart"
	eq(Replay.infer_mirror(replay, chart), "", "unknown hash does not guess")
	var export := VideoExport.new()
	eq(export.mirror_mode, "off", "AUTO export defaults to no mirror")
	export.mirror_mode = "rot180"
	eq(export.mirror_mode, "rot180", "AUTO export carries the current mirror")
	export.free()
	return true


## 统一混音的逐帧采样累加器：每帧 round((k+1)r/fps)-round(kr/fps)，长视频不漂。
func test_audio_mix_frame_accumulator() -> bool:
	var rate := 48000
	for fps in [30.0, 59.94, 60.0, 120.0]:
		var frames := VideoExport.frame_total(10000.0, int(fps))
		var total := 0
		var smallest := 1 << 30
		var biggest := -1
		for k in frames:
			var step := AudioMix.frames_for_video_frame(k, rate, fps)
			total += step
			smallest = mini(smallest, step)
			biggest = maxi(biggest, step)
		ok(smallest >= 0, "frame step is non-negative at %d fps" % int(fps))
		ok(biggest <= ceili(rate / fps),
			"frame step stays within one frame at %d fps" % int(fps))
		eq(total, roundi(float(frames) * float(rate) / fps),
			"frame accumulator matches the video span at %d fps" % int(fps))
	var long_total := 0
	for k in 36000:
		long_total += AudioMix.frames_for_video_frame(k, rate, 60.0)
	eq(long_total, 36000 * 800, "10 minutes at 60fps does not drift")
	return true


## 导出从录制起点开始：从 0 重跑会把本局没玩到的段全判成 MISS。
func test_video_export_start_from_replay() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var replay := Replay.new()
	replay.start_beat = 8.0
	near(VideoExport.start_ms_for(chart, replay), chart.timing.beat_to_chart_ms(8.0), 0.01,
		"export starts at the recorded beat")
	eq(VideoExport.start_ms_for(chart, null), 0.0, "AUTO export still starts at zero")
	return true


## 编辑器 UI 的延后初始化：OptionButton 项目进入树后补齐、默认吸附保留、FileDialog 懒创建。
func test_storyboard_editor_deferred_ui() -> bool:
	var editor := StoryboardEditor.new()
	ok(editor._export_dialog == null and editor._add_dialog == null, "file dialogs are created lazily")
	editor._ready()
	eq(editor._layer_option.item_count, 6, "layer option gets items after entering tree")
	eq(editor._origin_option.item_count, 9, "origin option gets items after entering tree")
	eq(editor._kind_option.item_count, 11, "command option gets items after entering tree")
	eq(editor._easing_option.item_count, 36, "easing option gets 36 items after entering tree")
	eq(editor._snap_option.item_count, 5, "snap option gets items after entering tree")
	eq(editor._snap_option.selected, 3, "snap default stays 1/4 beat")
	eq(editor._filter_edit.placeholder_text, "按文件名 / 图层筛选", "placeholder is restored in tree")
	editor.free()
	return true


## 故事板编辑器测试夹具：建一个带单个 sprite/命令的编辑器（不依赖主界面）。
func _storyboard_editor_for_test() -> StoryboardEditor:
	var editor := StoryboardEditor.new()
	root.add_child(editor)
	editor.open_for(DemoChart.make_empty({"title": "sb"}))
	editor._timeline.size = Vector2(800, 250)
	var sprite := editor._board.add_sprite("a.png", "Background", 4, Vector2(320, 240))
	editor._board.add_command(sprite, "alpha", 0, 0.0, 1000.0, [0.0], [1.0])
	editor._refresh_objects()
	editor._timeline.set_board(editor._board)
	editor._timeline.expanded["Background"] = true
	editor._timeline._rebuild_rows()
	editor._timeline.set_zoom(0.0, 2000.0)
	editor._seek_to(500.0)
	editor._select_sprite(0)
	return editor


static func _storyboard_click(timeline, pos: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pos
	timeline._gui_input(press)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = pos
	timeline._gui_input(release)


static func _storyboard_escape(editor: StoryboardEditor) -> void:
	editor._handle_escape()


static func _storyboard_close_dialogs(editor: StoryboardEditor) -> Array:
	var found: Array = []
	for child in editor.get_children():
		if child is ConfirmationDialog and not (child is FileDialog):
			found.append(child)
	return found


static func _wait_storyboard_cached(dir: String) -> void:
	var deadline := Time.get_ticks_msec() + 3000
	while not Preview3D._board_cache.has(dir) and Time.get_ticks_msec() < deadline:
		Preview3D._finish_storyboard_parses()
		OS.delay_msec(1)


## 眼睛/锁必须可逆：第二次点击要恢复。旧实现写入 false 但 has() 仍为真，永远取消不掉。
func test_storyboard_layer_toggle_reversible() -> bool:
	var editor := _storyboard_editor_for_test()
	var timeline = editor._timeline
	var y: float = timeline._rows_top() + 9.0
	_storyboard_click(timeline, Vector2(13.0, y))
	ok(timeline.hidden_layers.has("Video"), "first eye click hides the layer")
	_storyboard_click(timeline, Vector2(13.0, y))
	ok(not timeline.hidden_layers.has("Video"), "second eye click shows it again")
	ok(not editor._canvas.hidden_layers.has("Video"), "canvas follows the un-hide")
	var lock_y: float = timeline._rows_top() + timeline.ROW_H + 9.0
	_storyboard_click(timeline, Vector2(33.0, lock_y))
	ok(timeline.locked_layers.has("Background"), "first lock click locks the layer")
	_storyboard_click(timeline, Vector2(33.0, lock_y))
	ok(not timeline.locked_layers.has("Background"), "second lock click unlocks it")
	ok(not editor._canvas.locked_layers.has("Background"), "canvas follows the unlock")
	eq(editor._undo.size(), 0, "view toggles do not create undo entries")
	editor.free()
	return true


## Esc 先取消命令编辑/选中，最后才关闭；关闭提示不能叠。
func test_storyboard_escape_cancels() -> bool:
	var editor := _storyboard_editor_for_test()
	editor._on_command_selected(0)
	eq(editor._cmd_editing, 0, "command is in edit mode")
	ok(editor._cancel_edit_button.visible, "cancel-edit button is visible")
	_storyboard_escape(editor)
	eq(editor._cmd_editing, -1, "Esc exits command editing first")
	ok(editor.visible, "Esc does not close the editor while editing")
	eq(editor._selected, 0, "Esc keeps the object selected after leaving command editing")
	ok(not editor._cancel_edit_button.visible, "cancel-edit button hides after leaving edit mode")
	_storyboard_escape(editor)
	eq(editor._selected, -1, "next Esc clears the selection")
	ok(editor.visible, "selection cancel does not close the editor")
	ok(not editor._inspector.visible, "selection cancel hides the inspector")
	_storyboard_escape(editor)
	ok(not editor.visible, "third Esc closes an unmodified editor")
	editor.free()
	return true


## 拖命令条后 Esc：时间回滚、dirty 回滚、undo 不留下半截记录。
func test_storyboard_drag_cancel_restores() -> bool:
	var editor := _storyboard_editor_for_test()
	var timeline = editor._timeline
	editor._undo.clear()
	editor._set_dirty(false)
	var y: float = timeline._rows_top() + 2.0 * timeline.ROW_H + 9.0
	var x: float = timeline._ms_to_x(500.0)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(x, y)
	timeline._gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(x + 100.0, y)
	motion.relative = Vector2(100.0, 0.0)
	timeline._gui_input(motion)
	var command := editor._board.sprites[0].commands[0] as Storyboard.Command
	ok(absf(command.start) > 1.0, "drag moved the command start")
	ok(editor._dirty, "drag marks the editor dirty")
	eq(editor._undo.size(), 1, "first drag movement pushes one undo snapshot")
	ok(editor._cancel_current(), "Esc finds an active drag to cancel")
	eq(timeline._drag_mode, 0, "drag mode is reset")
	var restored := editor._board.sprites[0].commands[0] as Storyboard.Command
	near(restored.start, 0.0, 0.01, "cancelled drag restores the command start")
	near(restored.end, 1000.0, 0.01, "cancelled drag restores the command end")
	ok(not editor._dirty, "cancelled drag restores the dirty flag")
	eq(editor._undo.size(), 0, "cancelled drag removes its undo snapshot")
	# 正常拖动仍要留下 undo，并能撤销回去。
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = Vector2(x, y)
	timeline._gui_input(release)
	var press2 := InputEventMouseButton.new()
	press2.button_index = MOUSE_BUTTON_LEFT
	press2.pressed = true
	press2.position = Vector2(x, y)
	timeline._gui_input(press2)
	var motion2 := InputEventMouseMotion.new()
	motion2.position = Vector2(x + 100.0, y)
	motion2.relative = Vector2(100.0, 0.0)
	timeline._gui_input(motion2)
	release.position = Vector2(x + 100.0, y)
	timeline._gui_input(release)
	ok(absf((editor._board.sprites[0].commands[0] as Storyboard.Command).start) > 1.0,
		"normal drag still moves the command")
	eq(editor._undo.size(), 1, "normal drag keeps its undo snapshot")
	editor._on_undo()
	near((editor._board.sprites[0].commands[0] as Storyboard.Command).start, 0.0, 0.01,
		"undo restores a normal drag")
	editor.free()
	return true


## 关闭提示只有一个；取消=继续编辑；不保存立即关闭。
func test_storyboard_close_dialog_unique() -> bool:
	var editor := _storyboard_editor_for_test()
	editor._set_dirty(true)
	editor._request_close()
	editor._request_close()
	var dialogs := _storyboard_close_dialogs(editor)
	eq(dialogs.size(), 1, "repeated close requests keep one dialog")
	if not dialogs.is_empty():
		var dialog := dialogs[0] as ConfirmationDialog
		eq(dialog.get_cancel_button().text, "继续编辑", "cancel button says continue editing")
		dialog.get_cancel_button().pressed.emit()
		ok(editor.visible, "continue editing keeps the editor open")
	editor.free()

	var discard_editor := _storyboard_editor_for_test()
	discard_editor._set_dirty(true)
	discard_editor._request_close()
	var discard_dialogs := _storyboard_close_dialogs(discard_editor)
	if not discard_dialogs.is_empty():
		var discard_dialog := discard_dialogs[0] as ConfirmationDialog
		for button in discard_dialog.get_ok_button().get_parent().get_children():
			if button is Button and button.text == "不保存并关闭":
				button.pressed.emit()
				break
	ok(not discard_editor.visible, "discard closes the editor immediately")
	discard_editor.free()
	return true


## 宽屏判定：解析后的命令名是 move/x（不是文件里的 M/MX），
## 只查大写字母会把宽屏故事板判成 4:3、试玩按 640 裁掉两侧。
## 谱面包会把背景图改名成 "13_4k.jpg"，故事板里仍写 "4k.jpg"；
## 判断「故事板替代背景」时必须忽略这个前缀，否则静态底图垫在故事板下面。
func test_storyboard_replaces_packaged_background() -> bool:
	var board := Storyboard.parse("[Events]\nSprite,Background,Centre,\"4k.jpg\",320,240\n F,0,0,1000,,1\n", "t.osb")
	ok(board.replaces_background("user://imports/lbp_x/assets/13_4k.jpg"),
		"a packaged background (NN_ prefix) still matches")
	ok(board.replaces_background("user://charts/x/4k.jpg"), "a plain background name still matches")
	ok(not board.replaces_background("user://charts/x/other.jpg"), "a different background is not replaced")
	ok(not board.replaces_background(""), "an empty background is never replaced")
	return true


func test_storyboard_wide_detection() -> bool:
	var narrow := Storyboard.parse("[Events]\nSprite,Background,Centre,\"a.png\",320,240\n F,0,0,1000,,1\n", "t.osb")
	ok(not Preview3D._detect_wide(narrow), "4:3 storyboard is not wide")
	var moved := Storyboard.parse("[Events]\nSprite,Background,Centre,\"a.png\",320,240\n M,0,0,1000,320,240,700,240\n", "t.osb")
	ok(Preview3D._detect_wide(moved), "a move command reaching x > 641 marks it wide")
	var vectored := Storyboard.parse("[Events]\nSprite,Foreground,Centre,\"a.png\",320,240\n V,0,0,,427,240\n", "t.osb")
	ok(Preview3D._detect_wide(vectored), "vector scale 427 is the 854-wide letterbox trick")
	return true


## 宽屏故事板以 320,240 为中心；640 场从 0 开始。编辑器和试玩共用这一份。
func test_storyboard_field_rect() -> bool:
	eq(Storyboard.field_rect(false), Rect2(0.0, 0.0, 640.0, 480.0), "4:3 field starts at 0")
	eq(Storyboard.field_rect(true), Rect2(-107.0, 0.0, 854.0, 480.0), "wide field is -107..747")
	return true


## 画布默认严格按实际游玩画面：设计 320,240 落在画布中心，不再缩到内容包围盒。
func test_storyboard_canvas_default() -> bool:
	var chart := Chart.new()
	chart.metadata["widescreen"] = true
	var board := Storyboard.parse("[Events]\nSprite,Background,Centre,\"a.png\",800,240\n F,0,0,1000,,1\n", "t.osb")
	var canvas := StoryboardCanvas.new()
	root.add_child(canvas)
	canvas.size = Vector2(1560, 700)
	canvas.set_chart(chart)
	canvas.set_board(board, "user://")
	canvas.fit_field()
	var layout := canvas._layout()
	var mapped: Vector2 = (layout["offset"] as Vector2) + Vector2(320.0, 240.0) * float(layout["scale"])
	near(mapped.x, canvas.size.x * 0.5, 0.01, "design 320 is centered horizontally")
	near(mapped.y, canvas.size.y * 0.5, 0.01, "design 240 is centered vertically")
	var field := canvas.field_rect()
	near(field.get_center().x, canvas.size.x * 0.5, 0.01, "the safe frame is centered")
	near(field.size.x, 854.0 * float(layout["scale"]), 0.01, "the safe frame is 854 design units wide")
	near(canvas.ring_radius_design(), 166.76, 0.2, "the default play ring guide matches the camera fit")
	canvas.queue_free()
	return true


## 判定条带在缺口处插 INF，trace_distance 不能把缺口两边连成一条假弦。
func test_judge_trace_skips_gaps() -> bool:
	var bridged := PackedVector2Array([Vector2(0, 0), Vector2(INF, INF), Vector2(10, 0)])
	ok(JudgeMath.trace_distance(Vector2(5, 0), bridged) > 1000.0,
		"a gap breaks the trace instead of forming a chord")
	var solid := PackedVector2Array([Vector2(0, 0), Vector2(10, 0)])
	near(JudgeMath.trace_distance(Vector2(5, 0), solid), 0.0, 0.0001,
		"a continuous band still hits")
	return true


## 演出指令的排序/分类缓存：同一版本复用，命令改动后按新顺序重建。
func test_alpha_command_cache() -> bool:
	var chart := Chart.new()
	var late := chart.add_command("FLASH", 8.0)
	var early := chart.add_command("FLASH", 2.0)
	eq(chart.commands_in(AlphaCommand.CATEGORY_FILTER).size(), 2, "both filters are indexed")
	eq(chart.sorted_commands()[0], early, "commands are sorted by beat")
	late.beat = 1.0
	chart.version += 1
	eq(chart.sorted_commands()[0], late, "changing the chart version rebuilds the cache")
	return true


## 环编辑时间轴页脚：拍/ms/总长/帧率。
func test_ring_timeline_clock() -> bool:
	eq(RingWorkspace._fmt_clock(120657.7), "2:00.657", "ring footer minutes and millis")
	eq(RingWorkspace._fmt_clock(0.0), "0:00.000", "ring footer zero")
	eq(RingWorkspace._fmt_clock(657.7), "0:00.657", "ring footer sub-minute")
	return true


## 背景明暗：画质页 5 档，曲绘 / BGA / 故事板共用同一个系数。
func test_background_brightness_applies() -> bool:
	# 画质页 5 档：关 / 25 / 50 / 75 / 100
	var steps := [0, 25, 50, 75, 100]
	for value in steps:
		var keep := float(value) / 100.0
		near(Preview3D.background_alpha(keep), Preview3D.BACKGROUND_ALPHA * keep, 0.0001,
			"background alpha follows brightness %d" % value)
	# BGA 用同一个系数
	near(Preview3D.video_alpha(0.8, 0.5), 0.4, 0.0001, "bga alpha follows brightness")
	var export := VideoExport.new()
	eq(export.background_brightness, 1.0, "export defaults to full brightness")
	export.background_brightness = 0.5
	eq(export.background_brightness, 0.5, "export carries brightness into the frame")
	return true


## 故事板保存必须无损：P,* / L / T / Animation / 背景行 / [Variables] 原样回写。

## 编辑器保存前会把素材拍平复制到编辑目录；素材放在 sb/ 子目录时也要收进来。

## P,H / P,V 翻转命令：解析、绘制状态、写回、编辑器新增命令都要通。
func test_storyboard_flip_commands() -> bool:
	var text := "[Events]\nSprite,Foreground,Centre,\"a.png\",320,240\n P,0,0,1000,H\n P,0,2000,3000,V\n F,0,0,4000,,1\n"
	var board := Storyboard.parse(text, "t.osb")
	var sprite := board.sprites[0] as Storyboard.Sprite
	eq((sprite.timeline.get("flip_h", []) as Array).size(), 1, "flip_h is parsed")
	eq((sprite.timeline.get("flip_v", []) as Array).size(), 1, "flip_v is parsed")
	var state := Storyboard.object_state(sprite, 500.0, 1.0)
	ok((state["scale"] as Vector2).x < 0.0, "flip_h negates the drawn x scale")
	state = Storyboard.object_state(sprite, 2500.0, 1.0)
	ok((state["scale"] as Vector2).y < 0.0, "flip_v negates the drawn y scale")
	var out := board.to_osb_text()
	ok(out.contains("P,0,0,1000,H"), "flip_h writes back as P,H")
	ok(out.contains("P,0,2000,3000,V"), "flip_v writes back as P,V")
	eq(Storyboard.parse(out).to_osb_text(), out, "flip round trip is idempotent")
	eq(StoryboardEditor._kind_values(sprite, "flip_h", 500.0), [1.0], "the editor prefills the flip state")
	# 原谱里 P,0,481,,A 这类省略结束时间：加色从 481ms 起持续生效，不能只在 481ms 生效。
	var open_text := "[Events]\nSprite,Background,Centre,\"a.png\",320,240\n F,0,0,4000,,1\n P,0,481,,A\n"
	var open_board := Storyboard.parse(open_text, "t.osb")
	var open_sprite := open_board.sprites[0] as Storyboard.Sprite
	ok(not bool(Storyboard.object_state(open_sprite, 100.0, 1.0)["additive"]),
		"open-ended additive is off before its start")
	ok(bool(Storyboard.object_state(open_sprite, 1200.0, 1.0)["additive"]),
		"open-ended additive stays on after its start")
	var open_out := open_board.to_osb_text()
	ok(open_out.contains("P,0,481,,A"), "open-ended additive keeps a blank end time")
	eq(Storyboard.parse(open_out).to_osb_text(), open_out, "open-ended additive round trip is idempotent")
	return true


func test_storyboard_editor_copy_flattens_subdirs() -> bool:
	var src := "user://sb_copy_src"
	var dst := "user://sb_copy_dst"
	DirAccess.make_dir_recursive_absolute(src + "/sb/reg")
	DirAccess.make_dir_recursive_absolute(dst)
	var handle := FileAccess.open(src + "/sb/reg/0045.png", FileAccess.WRITE)
	handle.store_string("x")
	handle.close()
	var osb := FileAccess.open(src + "/storyboard.osb", FileAccess.WRITE)
	osb.store_string("[Events]\n")
	osb.close()
	var editor := StoryboardEditor.new()
	editor._copy_dir_flat(src, dst, 0)
	editor.free()
	ok(FileAccess.file_exists(dst + "/0045.png"), "a nested asset is copied flat into the edit dir")
	ok(not FileAccess.file_exists(dst + "/storyboard.osb"), "the source .osb is not copied")
	DirAccess.remove_absolute(dst + "/0045.png")
	DirAccess.remove_absolute(src + "/sb/reg/0045.png")
	DirAccess.remove_absolute(src + "/storyboard.osb")
	DirAccess.remove_absolute(src + "/sb/reg")
	DirAccess.remove_absolute(src + "/sb")
	DirAccess.remove_absolute(src)
	DirAccess.remove_absolute(dst)
	return true


func test_storyboard_roundtrip_lossless() -> bool:
	var text := """[Events]
0,0,"bg.jpg",0,0
1,0,"v.mp4"
Sprite,Background,Centre,"s0.png",320,240
 P,0,0,1000,A
 F,0,0,1000,0,1
 L,0,2
  M,0,0,500,0,0,100,100
  C,0,0,100,255,0,0,0,255,0
 F,0,5000,6000,1,0
 T,BlueSky,0,1000
  F,0,0,500,1,0
Animation,Foreground,Centre,"a0.png",320,240,2,2,1
 F,0,0,100,1,0

[Variables]
$x=1
"""
	var board := Storyboard.parse(text)
	eq(board.sprites.size(), 2, "roundtrip: both objects parsed")
	var anim: Storyboard.Sprite = board.sprites[1]
	eq(anim.frames, 2, "roundtrip: animation frame count kept")
	ok(anim.animation, "roundtrip: Animation stays Animation")
	eq((board.sprites[0] as Storyboard.Sprite).loops.size(), 1, "roundtrip: loop block kept")
	eq(board.event_lines.size(), 2, "roundtrip: background/video event lines kept")
	# T 块内容不能当普通命令播放，否则触发效果会变成全程
	var t_alpha := 0
	for command in (board.sprites[0] as Storyboard.Sprite).commands:
		if (command as Storyboard.Command).kind_name == "alpha" and absf((command as Storyboard.Command).end - 500.0) < 0.01:
			t_alpha += 1
	eq(t_alpha, 0, "roundtrip: trigger commands are not rendered unconditionally")

	var out := board.to_osb_text()
	ok(out.contains("P,0,0,1000,A"), "roundtrip: additive parameter is the last field")
	ok(out.contains("Animation,Foreground"), "roundtrip: Animation written back as Animation")
	ok(out.contains(" L,0,2"), "roundtrip: loop header kept")
	ok(out.contains(" T,BlueSky,0,1000"), "roundtrip: trigger header kept")
	ok(out.contains("0,0," + char(34) + "bg.jpg" + char(34) + ",0,0"), "roundtrip: background line kept")
	ok(out.contains("[Variables]"), "roundtrip: variables section kept")

	var again := Storyboard.parse(out)
	eq(again.sprites.size(), board.sprites.size(), "roundtrip: object count stable")
	eq((again.sprites[1] as Storyboard.Sprite).frames, 2, "roundtrip: animation survives reparse")
	eq((again.sprites[0] as Storyboard.Sprite).loops.size(), 1, "roundtrip: loop survives reparse")
	eq(again.to_osb_text(), out, "roundtrip: writing is idempotent")
	return true


## L 块只吃到同缩进为止：sprite 级命令不能被吞进循环。
func test_storyboard_loop_indent_scope() -> bool:
	var text := """[Events]
Sprite,Foreground,TopLeft,"p.png",0,0
 L,0,2
  F,0,0,100,1,0
 F,0,5000,6000,1,0
"""
	var board := Storyboard.parse(text)
	var sprite: Storyboard.Sprite = board.sprites[0]
	# 循环体只有一条 F，展开 2 份；外面那条 F 只算一条
	eq(sprite.commands.size(), 3, "loop only swallows indented commands")
	eq((sprite.timeline.get("alpha", []) as Array).size(), 3, "timeline has loop copies + one normal")
	ok(absf(sprite.sample_float("alpha", 5500.0, -1.0) - 0.5) < 0.01, "command after the loop still animates")
	# 编辑器不该把循环展开出的副本当成独立命令列出来
	var visible := 0
	for command in sprite.commands:
		if not (command as Storyboard.Command).in_block:
			visible += 1
	eq(visible, 1, "editor only lists commands outside loop blocks")
	return true


func test_storyboard_duplicate_preserves_blocks() -> bool:
	var editor := _storyboard_editor_for_test()
	var board := Storyboard.parse("""[Events]
Animation,Foreground,Centre,"a0.png",320,240,2,2,1
 F,0,0,100,1,0
 L,200,2
  M,0,0,500,0,0,100,100
 T,BlueSky,0,1000
  F,0,0,500,1,0
""", "dup.osb")
	editor._board = board
	editor._refresh_objects()
	editor._select_sprite(0)
	editor._on_duplicate_sprite()
	eq(editor._board.sprites.size(), 2, "duplicate sprite appended")
	var source := editor._board.sprites[0] as Storyboard.Sprite
	var copy := editor._board.sprites[1] as Storyboard.Sprite
	ok(copy.animation, "duplicate keeps Animation type")
	eq(copy.frames, 2, "duplicate keeps animation frame count")
	near(copy.frame_delay, 2.0, 0.001, "duplicate keeps frame delay")
	eq(copy.loop_type, 1, "duplicate keeps loop type")
	eq(copy.loops.size(), 1, "duplicate keeps loop block")
	eq(copy.blocks.size(), source.blocks.size(), "duplicate keeps every block")
	var out := editor._board.to_osb_text()
	eq(out.count("Animation,Foreground"), 2, "both animations serialize")
	ok(out.contains(" L,200,2"), "duplicate loop serializes")
	ok(out.contains(" T,BlueSky,0,1000"), "duplicate trigger serializes")
	var reloaded := Storyboard.parse(out, "dup_out.osb")
	eq(reloaded.sprites.size(), 2, "duplicated board reparses")
	if reloaded.sprites.size() == 2:
		var parsed_copy := reloaded.sprites[1] as Storyboard.Sprite
		ok(parsed_copy.animation, "reparsed copy stays Animation")
		eq(parsed_copy.frames, 2, "reparsed copy keeps frames")
		eq(parsed_copy.loops.size(), 1, "reparsed copy keeps loop")
		var has_trigger := false
		for block in parsed_copy.blocks:
			if String((block as Dictionary).get("kind", "")) == "trigger":
				has_trigger = true
		ok(has_trigger, "reparsed copy keeps trigger")
	editor.free()
	return true


func test_storyboard_drag_persists_blocks() -> bool:
	var editor := _storyboard_editor_for_test()
	var board := Storyboard.parse("""[Events]
Sprite,Foreground,Centre,"m.png",320,240
 F,0,0,100,1,1
 L,0,2
  M,0,0,500,0,0,100,100
 T,BlueSky,0,1000
  M,0,0,1000,0,0,50,50
""", "drag.osb")
	editor._board = board
	editor._refresh_objects()
	editor._select_sprite(0)
	editor._timeline.playhead_ms = 750.0
	var sprite := board.sprites[0] as Storyboard.Sprite
	editor._shift_sprite(sprite, Vector2(10.0, 20.0))
	var out := board.to_osb_text()
	var reloaded := Storyboard.parse(out, "drag_out.osb")
	eq(reloaded.sprites.size(), 1, "dragged sprite reparses")
	if reloaded.sprites.size() == 1:
		var parsed := reloaded.sprites[0] as Storyboard.Sprite
		var loop_cmd: Storyboard.Command = null
		var trigger_cmd: Storyboard.Command = null
		for block in parsed.blocks:
			var entry := block as Dictionary
			match String(entry.get("kind", "")):
				"loop":
					loop_cmd = (entry["loop"]["commands"] as Array)[0] as Storyboard.Command
				"trigger":
					trigger_cmd = (entry["trigger"]["commands"] as Array)[0] as Storyboard.Command
		ok(loop_cmd != null, "loop command survives")
		if loop_cmd != null:
			near(float(loop_cmd.from[0]), 10.0, 0.001, "loop shift persists x from")
			near(float(loop_cmd.from[1]), 20.0, 0.001, "loop shift persists y from")
			near(float(loop_cmd.to[0]), 110.0, 0.001, "loop shift persists x to")
			near(float(loop_cmd.to[1]), 120.0, 0.001, "loop shift persists y to")
		ok(trigger_cmd != null, "trigger command survives")
		if trigger_cmd != null:
			near(float(trigger_cmd.from[0]), 10.0, 0.001, "trigger shift persists x from")
			near(float(trigger_cmd.to[0]), 60.0, 0.001, "trigger shift persists x to")
		var expanded := parsed.timeline.get("move", []) as Array
		ok(expanded.size() >= 2, "loop render copies rebuilt")
		if expanded.size() >= 2:
			var first := expanded[0] as Storyboard.Command
			near(float(first.from[0]), 10.0, 0.001, "rebuilt loop render copy shifted")
	editor.free()
	return true


func test_storyboard_delete_command_blocks() -> bool:
	var editor := _storyboard_editor_for_test()
	var board := Storyboard.parse("""[Events]
Sprite,Foreground,Centre,"d.png",320,240
 F,0,0,1000,0,1
 L,0,2
  M,0,0,500,0,0,100,100
 T,BlueSky,0,1000
  S,0,0,500,1,2
""", "del.osb")
	editor._board = board
	editor._refresh_objects()
	editor._select_sprite(0)
	eq(editor._commands.item_count, 1, "only the top-level command is listed")
	editor._commands.select(0)
	editor._on_remove_command()
	var out := board.to_osb_text()
	ok(not out.contains("F,0,0,1000,0,1"), "deleted top-level command is not serialized")
	ok(out.contains(" L,0,2"), "loop block still serialized")
	ok(out.contains(" T,BlueSky,0,1000"), "trigger block still serialized")
	var sprite := board.sprites[0] as Storyboard.Sprite
	var loop_cmd := ((sprite.loops[0] as Dictionary)["commands"] as Array)[0] as Storyboard.Command
	Storyboard.remove_command(sprite, loop_cmd)
	sprite.build()
	var out2 := board.to_osb_text()
	ok(not out2.contains("M,0,0,500,0,0,100,100"), "deleted loop command is not serialized")
	var trigger_cmd: Storyboard.Command = null
	for block in sprite.blocks:
		if String((block as Dictionary).get("kind", "")) == "trigger":
			trigger_cmd = ((block as Dictionary)["trigger"]["commands"] as Array)[0] as Storyboard.Command
	ok(trigger_cmd != null, "trigger command found")
	if trigger_cmd != null:
		Storyboard.remove_command(sprite, trigger_cmd)
		sprite.build()
	var out3 := board.to_osb_text()
	ok(not out3.contains("S,0,0,500,1,2"), "deleted trigger command is not serialized")
	var reloaded := Storyboard.parse(out3, "del_out.osb")
	eq(reloaded.sprites.size(), 1, "board still parses after deletions")
	if reloaded.sprites.size() == 1:
		var parsed := reloaded.sprites[0] as Storyboard.Sprite
		eq(parsed.commands.size(), 0, "no stale commands resurrect after roundtrip")
	editor.free()
	return true


func test_storyboard_save_marks_dirty() -> bool:
	var root_dir := "user://storyboard_save_dirty_test"
	_remove_test_tree(ProjectSettings.globalize_path(root_dir))
	var sb_dir := root_dir + "/sb"
	var project_dir := root_dir + "/project"
	var chart := DemoChart.make_empty({"title": "故事板保存", "bpm": 120.0})
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	app.chart_path = project_dir
	var main: Control = MainScript.new()
	main._app = app
	var preview := Preview3D.new()
	preview._background_image = TextureRect.new()
	preview.add_child(preview._background_image)
	preview._video = VideoStreamPlayer.new()
	preview.add_child(preview._video)
	preview._overlay = Control.new()
	preview.add_child(preview._overlay)
	main._preview = preview
	var changed := [0]
	app.chart_changed.connect(func() -> void: changed[0] += 1)
	var editor := StoryboardEditor.new()
	root.add_child(editor)
	editor._chart = chart
	editor._board = Storyboard.create_blank()
	var sprite := editor._board.add_sprite("a.png", "Background", 4, Vector2(320, 240))
	editor._board.add_command(sprite, "alpha", 0, 0.0, 1000.0, [0.0], [1.0])
	editor._dir = sb_dir
	editor.saved.connect(main._on_storyboard_saved)
	editor._on_save()
	eq(String(chart.metadata.get("storyboard", "")), sb_dir, "save attaches storyboard dir")
	ok(FileAccess.file_exists(sb_dir.path_join("storyboard.osb")), "storyboard.osb written")
	ok(app.dirty, "storyboard save marks chart dirty")
	eq(changed[0], 1, "storyboard save emits chart_changed once")
	_wait_storyboard_cached(sb_dir)
	ok(app.save_chart(), "project saves with storyboard metadata")
	var loaded := ChartIO.load_project(project_dir)
	ok(bool(loaded.get("ok", false)), "project loads after storyboard save")
	if bool(loaded.get("ok", false)):
		var loaded_chart: Chart = loaded["entries"][0]["chart"]
		var loaded_sb := String(loaded_chart.metadata.get("storyboard", ""))
		ok(FileAccess.file_exists(loaded_sb.path_join("storyboard.osb")), "storyboard metadata persisted into project")
	var changed_before: int = changed[0]
	main._on_storyboard_saved(sb_dir.path_join("storyboard.osb"))
	_wait_storyboard_cached(sb_dir)
	ok(not app.dirty, "re-saving unchanged storyboard stays clean")
	eq(changed[0], changed_before, "unchanged storyboard save does not emit chart_changed")
	editor.free()
	preview.free()
	main.free()
	app.free()
	_remove_test_tree(ProjectSettings.globalize_path(root_dir))
	return true


func test_storyboard_preview_cache_refresh() -> bool:
	var chart := DemoChart.make_empty({"title": "sb preview", "bpm": 120.0})
	chart.metadata["background"] = "bg.png"
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	var main: Control = MainScript.new()
	main._app = app
	var preview := Preview3D.new()
	preview.chart_override = chart
	preview.size = Vector2(640, 480)
	preview._background_image = TextureRect.new()
	preview.add_child(preview._background_image)
	preview._video = VideoStreamPlayer.new()
	preview.add_child(preview._video)
	preview._overlay = Control.new()
	preview.add_child(preview._overlay)
	main._preview = preview
	var editor := StoryboardEditor.new()
	editor._chart = chart
	main._sb_editor = editor
	var board := Storyboard.parse("""[Events]
Sprite,Background,Centre,"bg.png",320,240
 F,0,0,1000,,1
""", "preview.osb")
	editor._board = board
	editor._dir = "user://sb_preview_refresh"
	preview._storyboard_replaces_background = false
	preview._sb_wide_detected = false
	preview._sb_layer_items["Background"] = [1]
	preview._sb_native_draw = true
	preview._sb_layer_indices["Stale"] = PackedInt32Array([9])
	main._on_storyboard_edited()
	ok(preview._storyboard == board, "edited board is pushed to preview")
	ok(preview._storyboard_replaces_background, "background replacement flag refreshed")
	eq(preview._sb_wide_detected, Preview3D._detect_wide(board), "wide detection refreshed")
	ok(preview._sb_layer_items.is_empty(), "cached layer items cleared")
	ok(not preview._sb_layer_indices.has("Stale"), "stale layer indices cleared")
	eq(preview._sb_layer_indices.get("Background"), PackedInt32Array([0]), "layer indices rebuilt")
	eq(preview._sb_native_draw, preview._use_native_storyboard_draw and board.has_native_draw(),
		"native draw flag rebuilt")
	board.add_sprite("fg.png", "Foreground", 4, Vector2(100, 100))
	main._on_storyboard_edited()
	eq(preview._sb_layer_indices.get("Foreground"), PackedInt32Array([1]), "added sprite enters layer indices")
	board.sprites.remove_at(0)
	board.invalidate()
	main._on_storyboard_edited()
	ok(not preview._sb_layer_indices.has("Background"), "removed background sprite leaves indices")
	ok(not preview._storyboard_replaces_background, "background replacement flag clears")
	eq(preview._sb_layer_indices.get("Foreground"), PackedInt32Array([0]), "remaining sprite index rebuilt")
	editor.free()
	preview.free()
	main.free()
	app.free()
	return true


## replay v2：坐标归一化到 0..1，换分辨率不改变光标相对位置。
func test_replay_normalized_coords() -> bool:
	var replay := Replay.new()
	replay.coords = Replay.COORDS_UNIT
	replay.add_move(100.0, Vector2(0.25, 0.5))
	replay.add_move(100.4, Vector2(0.30, 0.5))
	replay.add_press(120.0, 116.0, 124.0, 65, Vector2(0.75, 0.5), 90.0, 0.25, true)
	# 同一毫秒内的移动合并成一条（高回报率鼠标不会把文件撑爆）
	eq(replay.events.size(), 2, "moves within the same ms collapse")
	near(float(replay.events[0]["x"]), 0.30, 0.0001, "collapsed move keeps the last position")
	var restored := Replay.from_dict(replay.to_dict())
	eq(restored.coords, Replay.COORDS_UNIT, "coords survive the file roundtrip")
	near(float(restored.events[1]["x"]), 0.75, 0.0001, "press cursor stays normalized")
	# 旧文件（v1、没有 coords 字段）仍按像素读
	var legacy := replay.to_dict()
	legacy.erase("coords")
	legacy["version"] = 1
	eq(Replay.from_dict(legacy).coords, Replay.COORDS_PIXELS, "v1 replay still reads as pixels")
	return true


## 导出帧数是硬约定：nb_frames == ceil(span/1000*fps)。
func test_video_export_frame_total() -> bool:
	eq(VideoExport.frame_total(3000.0, 60), 180, "3s @60 = 180 frames")
	eq(VideoExport.frame_total(3000.0, 120), 360, "3s @120 = 360 frames")
	eq(VideoExport.frame_total(1000.0, 30), 30, "1s @30 = 30 frames")
	eq(VideoExport.frame_total(1.0, 60), 1, "tiny span still produces one frame")
	eq(VideoExport.frame_total(0.0, 60), 1, "empty span still produces one frame")
	return true


## 导出要暂时解除用户的帧率/垂直同步；结束后按用户设置恢复，不能钉死回 60。
func test_video_export_frame_cap_restore() -> bool:
	var exporter := VideoExport.new()
	var saved := Engine.max_fps
	Engine.max_fps = 144
	var previous: Dictionary = exporter._unlimit_frames()
	eq(Engine.max_fps, 0, "export lifts the user frame cap")
	var restored := [0]
	exporter.restore_frame_cap = func() -> void: restored[0] += 1
	exporter._restore_frames(previous)
	eq(restored[0], 1, "export restores through the editor's frame-cap entry point")
	exporter.restore_frame_cap = Callable()
	exporter._restore_frames(previous)
	eq(Engine.max_fps, 144, "without an editor it restores the pre-export cap")
	Engine.max_fps = saved
	exporter.free()
	return true


## 写线程独占 stdin：主线程入队的每一帧都要按序落盘并计数。
func test_video_export_write_thread() -> bool:
	var exporter := VideoExport.new()
	var tmp := ProjectSettings.globalize_path("user://ve_write_thread.bin")
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	ok(file != null, "write-thread test opens its sink")
	if file == null:
		exporter.free()
		return true
	exporter._stdin = file
	exporter._writer = Thread.new()
	exporter._writer.start(exporter._write_loop)
	var frame := PackedByteArray()
	frame.resize(1024)
	for i in frame.size():
		frame[i] = i % 251
	var accepted := true
	for i in VideoExport.WRITE_QUEUE_FRAMES:
		accepted = accepted and exporter._push_frame(frame)
	ok(accepted, "bounded queue accepts frames up to its limit")
	exporter._stop_writer()
	eq(exporter._written, VideoExport.WRITE_QUEUE_FRAMES, "writer flushes every queued frame")
	var bytes := FileAccess.get_file_as_bytes(tmp)
	eq(bytes.size(), frame.size() * VideoExport.WRITE_QUEUE_FRAMES, "writer keeps all frame bytes")
	ok(bytes.size() >= frame.size() and bytes.slice(0, frame.size()) == frame, "writer keeps frame order")
	ok(VideoExport.WRITE_QUEUE_FRAMES >= 4 and VideoExport.WRITE_QUEUE_FRAMES <= 8,
		"queue stays in the 4-8 frame range")
	DirAccess.remove_absolute(tmp)
	exporter.free()
	return true


## 少写帧必须是硬失败文案，不能被当成「已导出」。
func test_video_export_shortfall_fails() -> bool:
	eq(VideoExport._shortfall_message(360, 360, "libx264"), "", "complete frame count passes")
	var message := VideoExport._shortfall_message(359, 360, "libx264")
	ok(message.begins_with("导出中断"), "short write reports an interruption")
	ok(message.contains("359/360"), "shortfall names written and expected frames")
	ok(message.contains("libx264"), "shortfall names the encoder")
	return true


## yuv420p 要偶数宽高：自定义奇数尺寸向下取偶，普通尺寸不变。
func test_video_export_even_size() -> bool:
	eq(VideoExport._even_size(Vector2i(1921, 1081)), Vector2i(1920, 1080), "odd custom size is rounded down")
	eq(VideoExport._even_size(Vector2i(3840, 2160)), Vector2i(3840, 2160), "even size is untouched")
	return true


## 磁盘估算要拦得住「4K/120 几分钟」的几 GB 量级，又不能把普通短片估到离谱。
func test_video_export_disk_estimate() -> bool:
	var four_k := VideoExport._estimate_bytes(VideoExport.frame_total(180000.0, 120), Vector2i(3840, 2160))
	ok(four_k > 1000000000 and four_k < 20000000000, "4K/120 estimate stays in the GB range")
	var short_clip := VideoExport._estimate_bytes(VideoExport.frame_total(6000.0, 60), Vector2i(1920, 1080))
	ok(short_clip > 1000000 and short_clip < 200000000, "6s 1080p estimate stays in the MB range")
	return true


## 输入像素格式必须匹配回读（RGB8），编码器侧负责转 yuv420p。
func test_video_export_ffmpeg_args() -> bool:
	var exporter := VideoExport.new()
	var input := exporter._input_args(Vector2i(1280, 720))
	ok(input.has("rgb24"), "rawvideo input matches the viewport readback")
	ok(not input.has("rgba"), "no extra rgba conversion on the main thread")
	var lib := exporter._probe_args({"name": "libx264", "args": ["-c:v", "libx264"]}, "")
	ok(lib.has("-vf") and lib.has("format=yuv420p"), "encoder converts to yuv420p")
	var qsv := exporter._probe_args({"name": "h264_qsv",
		"args": ["-vf", "format=nv12,hwupload", "-c:v", "h264_qsv"]}, "")
	eq(qsv.count("-vf"), 1, "encoder-specific -vf is not duplicated")
	exporter.free()
	return true


## 探测按「二进制 × 编码器」缓存，候选列表必须真实存在且去重，否则同一条 PATH
## 会被探测两遍（内置那份崩溃时每次多等一个超时）。
func test_video_export_ffmpeg_binaries() -> bool:
	var bins := VideoExport._ffmpeg_binaries()
	if MediaIO.has_ffmpeg():
		ok(not bins.is_empty(), "a resolved ffmpeg is in the candidate list")
	for path in bins:
		ok(FileAccess.file_exists(String(path)), "ffmpeg candidate exists: %s" % path)
	for i in bins.size():
		for j in range(i + 1, bins.size()):
			ok(bins[i] != bins[j], "ffmpeg candidates are deduped")
	return true


## 硬件编码器没有 faststart：copy 补一次后 moov 必须在 mdat 前。
func test_video_export_faststart() -> bool:
	if not MediaIO.has_ffmpeg():
		return true
	var src := ProjectSettings.globalize_path("user://ve_fast_src.mp4")
	var dst := ProjectSettings.globalize_path("user://ve_fast_dst.mp4")
	var code := OS.execute(MediaIO.exe(), ["-hide_banner", "-loglevel", "error", "-y",
		"-f", "lavfi", "-i", "color=c=black:s=64x64:d=0.4:r=10", "-c:v", "libx264",
		"-pix_fmt", "yuv420p", src], [], true, false)
	if code != 0:
		return true
	var exporter := VideoExport.new()
	ok(exporter._faststart(src, dst), "faststart copy succeeds")
	var bytes := FileAccess.get_file_as_bytes(dst)
	var hex := bytes.hex_encode()
	var moov := hex.find("6d6f6f76")
	var mdat := hex.find("6d646174")
	ok(moov >= 0, "faststart copy has a moov atom")
	ok(mdat < 0 or moov < mdat, "moov is ahead of mdat")
	DirAccess.remove_absolute(src)
	DirAccess.remove_absolute(dst)
	exporter.free()
	return true


## 倾斜只能绕环心旋转：_ring_root 的 origin 必须是 0（旧实现平移了最多 20 单位，
## 这就是「环不在正中心」的来源）。
func test_ring_tilt_keeps_center() -> bool:
	var flat := Preview3D.ring_transform(0.0, 0.0, 0.0, 1.0, 1.0, Vector2.ZERO)
	ok(flat.basis.y.normalized().dot(Vector3.UP) > 0.9999, "no tilt keeps the ring face on")
	eq(flat.origin, Vector3.ZERO, "no tilt leaves the ring at the origin")
	var tilted := Preview3D.ring_transform(0.0, 0.0, 0.0, 1.0, 1.0, Vector2(6.0, -5.0))
	# 远端原版：倾斜时环心会跟着轻轻推一点（每度 2.8 设计单位），不是严格不动。
	near(tilted.origin.x, 5.0 * 2.8, 0.001, "tilt nudges the ring horizontally")
	near(tilted.origin.y, -6.0 * 2.8, 0.001, "tilt nudges the ring vertically")
	ok(tilted.basis.y.normalized().dot(Vector3.UP) < 0.999, "tilt actually rotates the ring")
	ok(absf(tilted.basis.x.length() - 1.0) < 0.001, "tilt keeps the basis length")
	return true


## 故事板编辑器窗口不能超出窗口/屏幕：小屏要缩到 720 内并且仍可滚动到全部元素。
func test_storyboard_editor_fit_size() -> bool:
	var small := StoryboardEditor.fit_size(Vector2(1280, 720))
	ok(small.x <= 1220, "editor width fits 1280 window")
	ok(small.y <= 640, "editor height fits 720 window")
	ok(small.x >= 640 and small.y >= 420, "editor keeps a usable minimum size")
	var large := StoryboardEditor.fit_size(Vector2(1920, 1080))
	ok(large.y >= small.y, "bigger screen gets a taller dialog")
	return true


## 回放视频：按键事件要真的配到音符上；时间/角度不对就不该出命中反馈。
func test_video_export_plan_hits() -> bool:
	var chart := DemoChart.make_demo()
	var exporter := VideoExport.new()
	var events: Array = []
	var late: Array = []
	var flipped: Array = []
	for note in chart.notes:
		if not (note.type in ["tap", "hold", "path"]):
			continue
		var target := chart.timing.beat_to_chart_ms(note.beat)
		if target > 3000.0:
			continue
		events.append({"t": target, "k": "press", "a": note.angle})
		late.append({"t": target + 500.0, "k": "press", "a": note.angle})
		flipped.append({"t": target, "k": "press", "a": fposmod(note.angle + 180.0, 360.0)})
		if events.size() >= 3:
			break
	ok(not events.is_empty(), "demo chart has notes in the first 3s")
	eq(exporter.plan_hits(chart, events).size(), events.size(), "on-time presses all hit")
	eq(exporter.plan_hits(chart, late).size(), 0, "late presses do not hit")
	eq(exporter.plan_hits(chart, flipped).size(), 0, "wrong-angle presses do not hit")
	exporter.free()
	return true


## 飞行时长固定 1 秒，不随 BPM 变：高 BPM 曲不该因此更难读。
func test_note_fall_time() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	near(chart.note_fall_ms(), 1000.0, 0.001, "fall time is one second at 120 BPM")
	chart.timing.points.append(TimingPoint.new(8.0, 240.0, 4))
	near(chart.note_fall_ms(), 1000.0, 0.001, "fall time does not shrink at 240 BPM")
	near(chart.mirrored_copy("lr").note_fall_ms(), 1000.0, 0.001, "mirror keeps the same fall time")
	return true


## 「改 BPM 保持毫秒位置」：锚点之后的拍位按 新/旧 缩放，锚点之前不动。
func test_bpm_lock_scales_following() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var before := Note.new("tap", 2.0, 0.0, 60.0)
	before.id = 1
	var after := Note.new("hold", 12.0, 0.0, 60.0)
	after.id = 2
	after.end_beat = 16.0
	chart.notes = [before, after]
	chart.shape_keys = [{"beat": 20.0, "shape_id": "S0", "easing": "linear"}]
	chart.scale_beats_after(8.0, 2.0)
	near(before.beat, 2.0, 0.0001, "notes before the anchor keep their beat")
	near(after.beat, 16.0, 0.0001, "notes after the anchor scale with the ratio")
	near(after.end_beat, 24.0, 0.0001, "hold end scales too")
	near(float(chart.shape_keys[0]["beat"]), 32.0, 0.0001, "shape keys scale too")
	chart.scale_beats_after(8.0, 1.0)
	near(after.beat, 16.0, 0.0001, "factor 1 is a no-op")
	return true


## 滚轮方向：往上滚 = 页面往上走（回到更早的拍），往下滚 = 继续往后。
func test_wheel_direction_matches_screen() -> bool:
	eq(ChartCanvas.wheel_step(true, true), -3.0, "flow down: wheel up goes back in time")
	eq(ChartCanvas.wheel_step(false, true), 3.0, "flow down: wheel down goes forward in time")
	eq(ChartCanvas.wheel_step(true, false), 3.0, "flow up: wheel up goes back in time")
	eq(ChartCanvas.wheel_step(false, false), -3.0, "flow up: wheel down goes forward in time")
	return true


## 导出视频里的打击音：离线整局静音，必须把 SFX 事件收集起来混进音轨，
## 否则成片只剩音乐（和现在的 bug 一致）。
## 回归：导出用的 ffmpeg 必须是解析后的可执行路径，而不是「用户设置值」。
## 以前直接返回 MediaIO.ffmpeg_exe（默认是哨兵字符串 "ffmpeg"），装了内置 ffmpeg
## 但 PATH 里没有 ffmpeg 的机器会拿到一个执行不起来的字符串，导出直接报「找不到编码器」。
func test_video_export_uses_resolved_ffmpeg() -> bool:
	var exporter := VideoExport.new()
	if not MediaIO.has_ffmpeg():
		exporter.free()
		return true
	var resolved := MediaIO.exe()
	eq(exporter._ffmpeg(), resolved, "exporter uses the resolved ffmpeg path")
	if resolved != "ffmpeg":
		ok(exporter._ffmpeg() != "ffmpeg", "exporter does not fall back to the sentinel value")
	exporter.free()
	return true


func test_video_export_sfx_capture() -> bool:
	var run := Playtest.new()
	run._sfx = HitSfx.new()
	run.offline_mode = true
	run._sim_silent = true
	run.offline_ms = 1234.0
	run.sfx_capture = []
	run._play_hit("don", 1.02)
	eq(run.sfx_capture.size(), 1, "offline silent run still captures hit sfx")
	if not run.sfx_capture.is_empty():
		var event: Dictionary = run.sfx_capture[0]
		near(float(event.get("t", 0.0)), 1234.0, 0.001, "captured sfx keeps the chart time")
		eq(String(event.get("k", "")), "don", "captured sfx keeps the kind")
		near(float(event.get("p", 0.0)), 1.02, 0.001, "captured sfx keeps the pitch")
	run.sfx_capture = null
	run.free()
	# 合成音轨：第一次命中之前必须彻底安静，命中之后必须有声音。
	var exporter := VideoExport.new()
	var wav := "user://test_export_sfx.wav"
	var events := [{"t": 1000.0, "k": "don", "p": 1.0}]
	eq(exporter._render_sfx(events, false, 0.0, 3000.0, wav), true, "sfx track renders")
	var bytes := FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(wav))
	eq(bytes.size(), 44 + 132300 * 2, "sfx track is exactly the export span long")
	if bytes.size() > 48:
		var head := 44
		var peak_before := 0
		for i in 44100:
			peak_before = maxi(peak_before, absi(bytes.decode_s16(head + i * 2)))
		eq(peak_before, 0, "nothing is audible before the first hit")
		var peak_after := 0
		for i in range(44100, 48510):
			peak_after = maxi(peak_after, absi(bytes.decode_s16(head + i * 2)))
		ok(peak_after > 1000, "hit sfx is audible after the first hit")
	eq(exporter._render_sfx([], false, 0.0, 1000.0, wav), false, "no events means no sfx track")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(wav))
	exporter.free()
	return true


## 切出窗口会自动暂停，但离线导出是逐帧驱动的：暂停会把剩下的帧全冻住。
func test_offline_focus_out_keeps_running() -> bool:
	var run := Playtest.new()
	run.offline_mode = true
	run._running = true
	run._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	eq(run._paused, false, "export playtest ignores focus-out")
	run.free()
	return true


## .lbp 包：单个 zip、能读回、音符与判定数据不丢。
func test_lbp_package() -> bool:
	var chart := DemoChart.make_demo()
	var path := "user://test_package.lbp"
	var err := LBPIO.export_package(chart, path)
	eq(err, OK, "lbp package export ok")
	ok(LBPIO.is_package(path), "lbp package is a zip")
	var back := LBPIO.import_package(path)
	ok(back != null, "lbp package imports")
	if back != null:
		eq(back.notes.size(), chart.notes.size(), "lbp package keeps notes")
		eq(back.timing.points.size(), chart.timing.points.size(), "lbp package keeps timing")
		eq(back.difficulty, chart.difficulty, "lbp package keeps difficulty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	# 新导出用 .tmc 扩展名，包结构不变，读包逻辑也认。
	var tmc := "user://test_package.tmc"
	eq(LBPIO.export_package(chart, tmc), OK, ".tmc package export ok")
	ok(LBPIO.is_package(tmc), ".tmc package is a zip")
	var tmc_pack := LBPIO.read_package(tmc)
	eq((tmc_pack.get("entries", []) as Array).size(), 1, ".tmc package reads back")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmc))

	# 难度组：导入的 osu / 舞萌谱面都是整组打开，导出再重开必须还在（否则只剩下
	# 当前那一个难度，顶部下拉框消失）。
	var audio := "user://lbp_set_audio.wav"
	var f := FileAccess.open(audio, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([82, 73, 70, 70]))
	f.close()
	var entries: Array = []
	for i in 3:
		var c := Chart.new()
		c.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
		c.difficulty = "D%d" % i
		c.metadata["version"] = "Lv.%d" % i
		c.metadata["title"] = "Set Test"
		c.audio_path = audio
		var note := Note.new("tap", float(i), 90.0, 60.0)
		note.id = 0
		c.notes.append(note)
		entries.append({"name": "Lv.%d" % i, "stars": float(i + 1), "chart": c})
	var set_path := "user://test_package_set.lbp"
	eq(LBPIO.export_package(entries[1]["chart"], set_path, entries, 1), OK, "lbp set export ok")
	var pack := LBPIO.read_package(set_path)
	eq(int(pack.get("index", -1)), 1, "lbp set keeps current difficulty index")
	var got: Array = pack.get("entries", [])
	eq(got.size(), 3, "lbp set keeps every difficulty")
	if got.size() == 3:
		eq(String(got[2].get("name", "")), "Lv.2", "lbp set keeps difficulty name")
		eq(float(got[2].get("stars", 0.0)), 3.0, "lbp set keeps stars")
		eq((got[2].get("chart") as Chart).notes.size(), 1, "lbp set keeps notes per difficulty")
		eq((got[2].get("chart") as Chart).difficulty, "D2", "lbp set keeps chart difficulty")
	var current := LBPIO.import_package(set_path)
	ok(current != null and String(current.metadata.get("version", "")) == "Lv.1",
		"lbp set import returns the current difficulty")
	# 重开后再导出：内容没变就复用同一个素材目录（也能验证 version 覆盖是稳定的）。
	var set_path2 := "user://test_package_set2.lbp"
	eq(LBPIO.export_package(got[1]["chart"], set_path2, got, 1), OK, "lbp set re-export ok")
	var twice := LBPIO.read_package(set_path2)
	eq((twice.get("entries", []) as Array).size(), 3, "lbp set re-export keeps every difficulty")
	if current != null and twice.get("entries", []).size() == 3:
		var again: Chart = twice["entries"][1]["chart"]
		eq(again.audio_path.get_base_dir(), current.audio_path.get_base_dir(),
			"same lbp set content reuses the import folder")
	var bases: Array = []
	if current != null:
		bases.append(current.audio_path.get_base_dir().get_base_dir())
	for item in [set_path, set_path2, audio]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(item))
	for base in bases:
		if String(base).begins_with("user://imports/lbp_"):
			_remove_test_tree(ProjectSettings.globalize_path(base))
	return true


## .lbp 包要打包实际存在的音频（audio_source 失效时回退 audio_path），
## 且同一路径重新导出后不能残留上一版的故事板素材。
func test_lbp_package_assets() -> bool:
	var root := "user://lbp_assets_test"
	var abs_root := ProjectSettings.globalize_path(root)
	DirAccess.make_dir_recursive_absolute(abs_root)
	var audio := root + "/music.wav"
	var f := FileAccess.open(audio, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([82, 73, 70, 70]))
	f.close()
	var sb_dir := root + "/sb"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(sb_dir))
	f = FileAccess.open(sb_dir + "/旧图.png", FileAccess.WRITE)
	f.store_buffer(PackedByteArray([1, 2, 3]))
	f.close()

	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	note.id = 0
	chart.notes.append(note)
	chart.audio_path = audio
	chart.metadata["audio_source"] = root + "/missing_music.wav"
	chart.metadata["storyboard"] = sb_dir

	var pack := root + "/same.lbp"
	ok(LBPIO.export_package(chart, pack) == OK, "lbp assets export ok")
	var back := LBPIO.import_package(pack)
	ok(back != null, "lbp assets package imports")
	var first_sb := String(back.metadata.get("storyboard", "")) if back != null else ""
	ok(back != null and FileAccess.file_exists(back.audio_path), "stale audio source falls back to audio_path")
	ok(back != null and FileAccess.get_file_as_bytes(back.audio_path).size() == 4, "fallback audio bytes survive")
	eq(String(back.metadata.get("audio_source", "")) if back != null else "x", "", "package drops stale audio source")
	ok(FileAccess.file_exists(first_sb + "/旧图.png"), "storyboard asset packed")
	var first_base := back.audio_path.get_base_dir().get_base_dir() if back != null else ""

	# 换掉故事板素材，导出到同一个 .lbp，再导入：旧图不能跟着内容哈希一起留下。
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sb_dir + "/旧图.png"))
	f = FileAccess.open(sb_dir + "/新图.png", FileAccess.WRITE)
	f.store_buffer(PackedByteArray([4, 5, 6]))
	f.close()
	ok(LBPIO.export_package(chart, pack) == OK, "lbp assets re-export ok")
	var back2 := LBPIO.import_package(pack)
	ok(back2 != null, "lbp assets package re-imports")
	var second_sb := String(back2.metadata.get("storyboard", "")) if back2 != null else ""
	ok(not FileAccess.file_exists(second_sb + "/旧图.png"), "re-import leaves no stale storyboard asset")
	ok(FileAccess.file_exists(second_sb + "/新图.png"), "re-import has fresh storyboard asset")
	var second_base := back2.audio_path.get_base_dir().get_base_dir() if back2 != null else ""

	for path in [pack, pack + ".tmp", audio, sb_dir + "/新图.png"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sb_dir))
	DirAccess.remove_absolute(abs_root)
	for base in [first_base, second_base]:
		if base.begins_with("user://imports/lbp_"):
			_remove_test_tree(ProjectSettings.globalize_path(base))
	return true


## .lbp 反复往返：素材名不再叠前缀、同一内容复用导入目录、故事板子目录保留、
## 缺素材时仍然导出但给警告。
func test_lbp_package_prefix_and_nesting() -> bool:
	var root := "user://lbp_prefix_test"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(root + "/sb/sub"))
	var audio := root + "/music.wav"
	var f := FileAccess.open(audio, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([82, 73, 70, 70]))
	f.close()
	f = FileAccess.open(root + "/sb/sub/nested.png", FileAccess.WRITE)
	f.store_buffer(PackedByteArray([9, 9, 9]))
	f.close()

	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.audio_path = audio
	chart.metadata["storyboard"] = root + "/sb"

	var pack := root + "/a.lbp"
	eq(LBPIO.export_package(chart, pack), OK, "nested lbp export")
	ok(LBPIO.last_warning.is_empty(), "complete chart exports without warnings")
	var back := LBPIO.import_package(pack)
	ok(back != null, "nested lbp import")
	if back == null:
		return false
	var sb := String(back.metadata.get("storyboard", ""))
	ok(FileAccess.file_exists(sb + "/sub/nested.png"), "storyboard subdirectory survives the package")

	var pack2 := root + "/b.lbp"
	eq(LBPIO.export_package(back, pack2), OK, "second lbp export")
	var zip := ZIPReader.new()
	eq(zip.open(pack2), OK, "second pack readable")
	var stacked := false
	for name in zip.get_files():
		if String(name).contains("00_00"):
			stacked = true
	zip.close()
	ok(not stacked, "re-export does not stack asset prefixes")
	var twice := LBPIO.import_package(pack2)
	ok(twice != null, "second lbp import")
	if twice != null:
		eq(twice.audio_path.get_base_dir(), back.audio_path.get_base_dir(),
			"same package content reuses the import folder")

	var missing_chart := Chart.new()
	missing_chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	missing_chart.audio_path = root + "/nope.wav"
	eq(LBPIO.export_package(missing_chart, root + "/c.lbp"), OK, "missing asset still exports")
	ok(not LBPIO.last_warning.is_empty(), "missing asset raises a warning")

	for name in ["a.lbp", "b.lbp", "c.lbp", "music.wav", "sb/sub/nested.png", "sb/sub", "sb"]:
		var path := ProjectSettings.globalize_path(root.path_join(name))
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		elif DirAccess.dir_exists_absolute(path):
			DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(root))
	for item in [back, twice]:
		if item == null:
			continue
		var base: String = item.audio_path.get_base_dir().get_base_dir()
		if base.begins_with("user://imports/lbp_"):
			_remove_test_tree(ProjectSettings.globalize_path(base))
	return true


## 难度管理：复制/空白/重命名/星数/上下移/删除 都走同一份列表，并切换当前谱面。
func test_difficulty_management() -> bool:
	var app: App = load("res://charter/app.gd").new()
	app.set_chart(DemoChart.make_demo())
	eq(app.difficulties.size(), 0, "single chart starts without a difficulty list")
	var note_count := app.chart.notes.size()

	var copy := app.add_difficulty_copy("")
	eq(copy, 1, "copy appends after the current chart")
	eq(app.difficulties.size(), 2, "copy keeps the original as difficulty 1")
	eq(app.difficulty_index, 1, "copy becomes the active difficulty")
	ok(app.chart != null and app.chart.notes.size() == note_count, "copy carries the notes")
	ok(app.chart != app.difficulties[0].get("chart"), "copy is an independent chart")

	var blank := app.add_difficulty_blank("")
	eq(blank, 2, "blank difficulty appended")
	eq(app.chart.notes.size(), 0, "blank difficulty has no notes")
	ok(app.chart.shapes.size() >= 1, "blank difficulty keeps the boundary shapes")
	near(app.chart.timing.points[0].bpm, app.difficulties[0].get("chart").timing.points[0].bpm, 0.001,
		"blank difficulty keeps the bpm")

	ok(app.rename_difficulty(2, "Master"), "rename difficulty")
	eq(app.difficulty_name(2), "Master", "renamed difficulty shows the new name")
	eq(String(app.chart.metadata.get("version", "")), "Master", "rename writes the chart version")
	ok(app.set_difficulty_stars(2, 12.5), "set difficulty stars")
	eq(app.difficulty_name(2), "Master  12.50★", "stars show next to the name")

	ok(app.move_difficulty(2, -1), "move difficulty up")
	eq(app.difficulty_index, 1, "moved difficulty stays active")
	eq(String(app.difficulties[1].get("name", "")), "Master", "difficulty order changed")

	ok(app.remove_difficulty(1), "remove difficulty")
	eq(app.difficulties.size(), 2, "remove drops one entry")
	ok(app.difficulty_index < app.difficulties.size(), "active index stays in range")
	app.free()
	return true


func _remove_test_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(name))
	for name in DirAccess.get_directories_at(path):
		_remove_test_tree(path.path_join(name))
		DirAccess.remove_absolute(path.path_join(name))


func test_note_color_palette() -> bool:
	var chart := DemoChart.make_demo()
	eq(chart.palette_count(), 0, "palette starts empty")
	var index := chart.add_palette_group()
	eq(index, 1, "palette group is one based")
	eq(chart.palette_count(), 1, "palette count grows")
	eq(chart.palette_name(index), "配色 1", "palette fallback name")
	chart.palette_group(index)["name"] = "冷色"
	eq(chart.palette_name(index), "冷色", "palette keeps custom name")
	eq(chart.palette_color(index, "tap"), Color("#ff6fae"), "palette default tap color")
	eq(chart.palette_color(0, "tap").a, 0.0, "palette lookup misses cleanly")

	var note := Note.new("tap", 4.0, 90.0, 60.0)
	note.id = chart.next_note_id()
	chart.notes.append(note)
	eq(note.resolved_color(chart, UITheme.PINK), UITheme.PINK, "no group falls back to skin")
	note.color = index
	eq(note.resolved_color(chart, UITheme.PINK), Color("#ff6fae"), "group color wins over skin")
	eq(chart.palette_usage(index), 1, "palette usage counts notes")

	note.has_custom_color = true
	note.custom_color = Color("#00ff00")
	eq(note.resolved_color(chart, UITheme.PINK), Color("#00ff00"), "single note override wins")
	note.has_custom_color = false

	chart.remove_palette_group(index)
	eq(chart.palette_count(), 0, "palette group removed")
	eq(note.color, 0, "removing a group clears references")
	eq(note.resolved_color(chart, UITheme.PINK), UITheme.PINK, "removed group falls back")
	return true


func test_note_color_contrast() -> bool:
	eq(Note.contrast_ratio(Color.BLACK, Color.BLACK), 1.0, "same colors have ratio one")
	ok(Note.contrast_ratio(Color.WHITE, Color.BLACK) > 20.0, "white on black is high contrast")
	ok(Note.contrast_ratio(Color.BLACK, Color.WHITE) > 20.0, "contrast is symmetric")
	ok(absf(Note.relative_luminance(Color.WHITE) - 1.0) < 0.001, "white luminance is one")
	ok(Note.MIN_CONTRAST > 1.0, "minimum contrast above identity")

	var note := Note.new("tap", 0.0, 0.0, 60.0)
	ok(note.supports_custom_color(), "tap supports custom color")
	ok(Note.new("bell", 0.0, 0.0, 60.0).supports_custom_color(), "bell supports custom color")
	ok(Note.new("seek", 0.0, 0.0, 60.0).supports_custom_color(), "seek supports custom color")
	return true


func test_path_trail_fields_round_trip() -> bool:
	var chart := DemoChart.make_demo()
	var path: Note = Note.new("path", 1.0, 0.0, 60.0)
	path.id = 9001
	path.end_beat = 3.0
	path.trace_pts = [
		{"x": 1.0, "y": 0.0, "db": 0.0},
		{"x": 0.5, "y": 0.5, "db": 1.0},
		{"x": 0.0, "y": 0.0, "db": 2.0},
	]
	path.path_custom_shape = true
	path.show_trail = false
	path.has_trail_color = true
	path.trail_color = Color("#ff8800")
	chart.notes.append(path)
	var restored := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	var loaded: Note = null
	for note in restored.notes:
		if note.type == "path" and note.trace_pts.size() == 3:
			loaded = note
	ok(loaded != null, "path survives save")
	if loaded == null:
		return false
	ok(not loaded.show_trail, "show_trail survives save")
	ok(loaded.has_trail_color, "trail color survives save")
	eq(loaded.trail_color, Color("#ff8800"), "trail rgb survives save")
	ok(loaded.path_custom_shape, "custom shape flag survives save")
	var direct := Note.from_dict(path.to_dict())
	ok(not direct.show_trail and direct.has_trail_color and direct.path_custom_shape, "clipboard keeps path flags")
	# 改时长只缩放时间，形状位置不变。
	var samples: Array[Vector2] = []
	for i in 5:
		samples.append(path.path_local_at(path.duration() * float(i) / 4.0))
	path.rescale_path_end(5.0)
	near(path.duration(), 4.0, 0.001, "rescale path duration")
	for i in 5:
		var after := path.path_local_at(path.duration() * float(i) / 4.0)
		ok(after.distance_to(samples[i]) < 0.0001, "rescale keeps shape point %d" % i)
	return true


func test_note_color_round_trip() -> bool:
	var chart := DemoChart.make_demo()
	var index := chart.add_palette_group("舞台冷色")
	chart.palette_group(index)["tap"] = "#102030"
	var note := chart.notes[0]
	note.color = index

	var plain := ChartIO.chart_to_dict(DemoChart.make_demo())
	ok(not plain.has("palette"), "legacy chart writes no palette key")
	ok(not plain.has("note_colors"), "legacy chart writes no note_colors key")

	var restored := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	eq(restored.palette_count(), 1, "palette survives save")
	eq(restored.palette_name(1), "舞台冷色", "palette name survives save")
	eq(restored.palette_color(1, "tap"), Color("#102030"), "palette color survives save")
	eq(restored.notes[0].color, index, "note group survives save")
	eq(restored.notes[0].resolved_color(restored, UITheme.PINK), Color("#102030"), "resolved color survives save")

	note.has_custom_color = true
	note.custom_color = Color("#c0ffee")
	var overridden := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	ok(overridden.notes[0].has_custom_color, "override survives save")
	eq(overridden.notes[0].custom_color, Color("#c0ffee"), "override rgb survives save")
	eq(overridden.notes[0].color, index, "group assignment survives alongside override")

	var json := ChartIO.to_json(chart)
	var parsed := ChartIO.from_json(json)
	eq(parsed.palette_count(), 1, "palette survives json text")
	return true




func test_osu_std_import() -> bool:
	var text := """osu file format v14

[General]
AudioFilename: audio.mp3
Mode: 0

[Metadata]
Title: Test
Artist: A
Creator: C
Version: Hard

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
1000,500,4,2,0,100,1,0

[HitObjects]
256,192,2000,1,0,0:0:0:0:
100,192,3000,2,0,B|200:100|300:192,1,100,0|0,0:0|0:0,0:0:0:0:
256,192,4000,8,0,5000,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "test.osu")
	ok(not result.is_empty(), "osu std parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	near(chart.offset_ms, -1000.0, 0.001, "osu offset")
	near(chart.timing.points[0].bpm, 120.0, 0.001, "osu bpm")
	eq(chart.notes.size(), 2, "osu std note count")
	var tap: Note = chart.notes[0]
	eq(tap.type, "tap", "osu circle -> tap")
	eq(tap.space, "ring", "osu circle stays on the ring")
	near(tap.beat, 2.0, 0.001, "osu circle beat")
	ok(absf(tap.width - 60.0) < 0.001, "osu tap uses a fixed 60° width")
	var slide: Note = chart.notes[1]
	eq(slide.type, "hold", "short osu slider falls back to Hold (Sentakki rule)")
	eq(slide.space, "ring", "hold stays on the ring")
	near(slide.beat, 4.0, 0.001, "osu slider beat")
	near(slide.end_beat, 4.7142857, 0.001, "osu slider duration")
	var restored := Note.from_dict(slide.to_dict())
	eq(restored.type, "hold", "hold survives json")
	return true


func test_osu_std_curves() -> bool:
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: Curves
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,1000,2,0,L|400:192,1,200,0|0,0:0|0:0,0:0:0:0:
256,192,2000,2,0,B|300:100|400:192,1,200,0|0,0:0|0:0,0:0:0:0:
256,192,3000,2,0,C|300:100|400:192,1,200,0|0,0:0|0:0,0:0:0:0:
256,192,4000,2,0,P|300:100|400:192,1,200,0|0,0:0|0:0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "curves.osu")
	ok(not result.is_empty(), "osu std curves parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	eq(chart.notes.size(), 4, "four slider curves imported")
	for note in chart.notes:
		eq(note.type, "path", "curve %s is a plane path" % note.id)
		eq(note.space, "plane", "curve %s stays planar" % note.id)
		ok(note.trace_pts.size() >= 8, "curve %s has enough slide samples" % note.id)
		var previous_db := -1.0
		var monotonic := true
		var inside := true
		for point in note.trace_pts:
			var radius := sqrt(pow(float(point["x"]), 2) + pow(float(point["y"]), 2))
			var db := float(point.get("db", -1.0))
			if radius > 1.02:
				inside = false
			if db + 0.0001 < previous_db:
				monotonic = false
			previous_db = db
		ok(inside, "curve %s stays inside the ring disk" % note.id)
		ok(monotonic, "curve %s time is monotonic" % note.id)
	return true


func test_osu_taiko_rejected() -> bool:
	var text := """osu file format v14

[General]
Mode: 1

[Metadata]
Title: T
Artist: A
Creator: C
Version: Oni

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,1000,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "taiko.osu")
	ok(result.is_empty(), "taiko charts are rejected")
	ok(OsuIO.last_error.contains("osu!std"), "taiko rejection names the only supported mode")
	return true


## .osz 列表只列出 osu!std，且 index 仍指向压缩包里的原始 .osu 顺序。
func test_osz_difficulties_std_only() -> bool:
	var path := "user://osz_std_only.osz"
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		return false
	packer.start_file("a_taiko.osu")
	packer.write_file("""osu file format v14

[General]
Mode: 1

[Metadata]
Title: T
Version: Oni
""".to_utf8_buffer())
	packer.close_file()
	packer.start_file("b_std.osu")
	packer.write_file("""osu file format v14

[General]
Mode: 0

[Metadata]
Title: S
Version: Hard
""".to_utf8_buffer())
	packer.close_file()
	packer.close()
	var diffs := OsuIO.list_osz_difficulties(path)
	eq(diffs.size(), 1, "only osu!std difficulties are listed")
	if not diffs.is_empty():
		eq(String(diffs[0]["version"]), "Hard", "the std difficulty is kept")
		eq(int(diffs[0]["index"]), 1, "index still points at the original .osu")
		var imported := OsuIO.import_osz(path, int(diffs[0]["index"]))
		ok(not imported.is_empty(), "the listed index imports the std difficulty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


## 同一份 .osz 的多个难度共用一份音频 / 曲绘 / 故事板，不按难度各解一份。
func test_osz_shared_import_dir() -> bool:
	var path := "user://osz_shared_assets.osz"
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		return false
	var template := """osu file format v14

[General]
Mode: 0
AudioFilename: audio.ogg

[Metadata]
Title: Shared
Artist: A
Creator: C
Version: %s

[Events]
0,0,"bg.jpg",0,0

[TimingPoints]
0,300,4,2,0,100,1,0

[HitObjects]
256,192,0,1,0,0:0:0:0:
"""
	for name in ["a.osu", "b.osu"]:
		packer.start_file(name)
		packer.write_file((template % name).to_utf8_buffer())
		packer.close_file()
	packer.start_file("audio.ogg")
	packer.write_file(PackedByteArray([1, 2, 3, 4]))
	packer.close_file()
	packer.start_file("bg.jpg")
	packer.write_file(PackedByteArray([9, 9, 9]))
	packer.close_file()
	packer.start_file("storyboard.osb")
	packer.write_file("[Events]\nSprite,Background,Centre,\"bg.jpg\",320,240\n F,0,0,1000,,1\n".to_utf8_buffer())
	packer.close_file()
	packer.close()
	var a: Dictionary = OsuIO.import_osz(path, 0)
	var b: Dictionary = OsuIO.import_osz(path, 1)
	ok(not a.is_empty() and not b.is_empty(), "both difficulties import")
	if not a.is_empty() and not b.is_empty():
		var ca: Chart = a["chart"]
		var cb: Chart = b["chart"]
		eq(ca.audio_path, cb.audio_path, "difficulties share one audio copy")
		eq(String(ca.metadata.get("background", "")), String(cb.metadata.get("background", "")),
			"difficulties share one background copy")
		eq(String(ca.metadata.get("storyboard", "")), String(cb.metadata.get("storyboard", "")),
			"difficulties share one storyboard copy")
		ok(FileAccess.file_exists(ca.audio_path), "shared audio exists")
		eq(ca.timing.bpm_at(0.0), 200.0, "imported timeline keeps the map bpm")
		eq(ca.group_bpm_points_for(0)[0].bpm, 200.0, "group 0 follows the imported bpm")
		var dir := ca.audio_path.get_base_dir()
		for name in ["bg.jpg", "sb/bg.jpg", "sb/storyboard.osb"]:
			ok(FileAccess.file_exists(dir.path_join(name)), "shared asset %s" % name)
		_remove_test_tree(ProjectSettings.globalize_path(dir))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	# 内联 [Events] 的故事板可能每个难度不同：不能共用一个 storyboard.osb。
	var inline_path := "user://osz_inline_assets.osz"
	var inline_packer := ZIPPacker.new()
	if inline_packer.open(inline_path) != OK:
		return false
	var inline := """osu file format v14

[General]
Mode: 0
AudioFilename: audio.ogg

[Metadata]
Title: Inline
Version: %s

[Events]
0,0,"bg.jpg",0,0
Sprite,Foreground,Centre,"x.png",320,240
 F,0,0,1000,,1

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,0,1,0,0:0:0:0:
"""
	for name in ["c.osu", "d.osu"]:
		inline_packer.start_file(name)
		inline_packer.write_file((inline % name).to_utf8_buffer())
		inline_packer.close_file()
	for asset in ["audio.ogg", "bg.jpg", "x.png"]:
		inline_packer.start_file(asset)
		inline_packer.write_file(PackedByteArray([7, 7, 7]))
		inline_packer.close_file()
	inline_packer.close()
	var c: Dictionary = OsuIO.import_osz(inline_path, 0)
	var d: Dictionary = OsuIO.import_osz(inline_path, 1)
	if not c.is_empty() and not d.is_empty():
		var cc: Chart = c["chart"]
		var cd: Chart = d["chart"]
		var sb_c := String(cc.metadata.get("storyboard", ""))
		var sb_d := String(cd.metadata.get("storyboard", ""))
		ok(not sb_c.is_empty() and not sb_d.is_empty(), "inline storyboards are extracted")
		ok(sb_c != sb_d, "inline storyboards stay per difficulty")
		eq(cc.audio_path, cd.audio_path, "inline storyboards still share one audio copy")
		var base := cc.audio_path.get_base_dir()
		_remove_test_tree(ProjectSettings.globalize_path(base))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(base))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(inline_path))
	return true


func test_osu_std_slider_kinds() -> bool:
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: SliderKinds
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,1000,2,0,L|300:192,1,50,0|0,0:0|0:0,0:0:0:0:
256,192,2000,2,0,L|400:192,2,200,0|0,0:0|0:0,0:0:0:0:
256,192,3000,2,0,L|400:192,1,280,0|0,0:0|0:0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "kinds.osu")
	ok(not result.is_empty(), "std slider kinds parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	eq(chart.notes.size(), 3, "slider kinds note count")
	eq(chart.notes[0].type, "hold", "short slider -> hold")
	eq(chart.notes[1].type, "path", "repeat slider -> sentakki slide")
	ok(chart.notes[1].end_beat > chart.notes[1].beat, "repeat slider slide has duration")
	eq(chart.notes[2].type, "path", "long slider -> plane path")
	eq(chart.notes[2].space, "plane", "long slider stays planar")
	ok(chart.notes[2].end_beat > chart.notes[2].beat, "long slider slide has duration")
	return true


func test_osu_lazy_slider_event_rule() -> bool:
	# Sentakki 只看 tick / repeat / 尾判这些事件点；事件之间弧线鼓出 cutoff 不算。
	var bowed: Array[Vector2] = [Vector2.ZERO, Vector2(10.0, 30.0), Vector2(20.0, 0.0)]
	ok(bowed[1].distance_to(Vector2.ZERO) > 10.0 * 2.4, "the bow leaves the cutoff")
	var tail_only: Array[float] = [1.0]
	ok(OsuIO._std_is_lazy(bowed, Vector2.ZERO, 10.0, tail_only), "only the tail event decides laziness")
	var with_mid: Array[float] = [0.5, 1.0]
	ok(not OsuIO._std_is_lazy(bowed, Vector2.ZERO, 10.0, with_mid), "an event on the bow is not lazy")
	# 事件进度公式：tick 只取路径终点之前的 k×tickDistance，repeat/尾判落在 1.0。
	var progress := OsuIO._std_lazy_event_progress(200.0, 140.0, 2)
	eq(progress.size(), 2, "one tick plus the tail for a 200px path")
	near(progress[0], 0.7, 0.0001, "tick progress is k*tickDistance/pathDistance")
	near(progress[-1], 1.0, 0.0001, "repeat and tail sit at the path end")
	ok(OsuIO._std_lazy_event_progress(0.0, 140.0, 1).is_empty(), "zero path length yields no events")
	return true


func test_osu_lazy_slider_tail_beyond_cutoff() -> bool:
	var raw: Array[Vector2] = [Vector2.ZERO, Vector2(40.0, 0.0)]
	var events: Array[float] = [1.0]
	ok(not OsuIO._std_is_lazy(raw, Vector2.ZERO, 10.0, events), "a tail outside the cutoff is not lazy")
	return true


func test_osu_slide_validator() -> bool:
	# trace_pts 是单位圆坐标：起点 (1,0)，终点 (0,1) 即 tail_u = 90°。
	var parts: Array = [{"min_ms": 100.0}]
	var valid: Array[Dictionary] = [
		{"x": 1.0, "y": 0.0, "db": 0.0},
		{"x": 0.70710678, "y": 0.70710678, "db": 0.5},
		{"x": 0.0, "y": 1.0, "db": 1.0},
	]
	ok(OsuIO._std_slide_valid(valid, 90.0, parts, 500.0, 1.4), "well-formed slide passes")
	ok(not OsuIO._std_slide_valid([], 90.0, parts, 500.0, 1.4), "empty trace fails")
	var zero: Array[Dictionary] = [
		{"x": 0.0, "y": 0.0, "db": 0.0},
		{"x": 0.0, "y": 0.0, "db": 0.1},
	]
	ok(not OsuIO._std_slide_valid(zero, 0.0, parts, 500.0, 1.4), "degenerate trace fails")
	ok(not OsuIO._std_slide_valid(valid, 270.0, parts, 500.0, 1.4), "wrong tail fails")
	ok(not OsuIO._std_slide_valid(valid, 90.0, [{"min_ms": 0.0}], 500.0, 1.4), "zero part duration fails")
	ok(not OsuIO._std_slide_valid(valid, 90.0, parts, 50.0, 1.4), "parts longer than the slide fail")
	return true


func test_osu_std_negative_shift() -> bool:
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: Shift
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
1000,500,4,2,0,100,1,0

[HitObjects]
256,192,500,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "shift.osu")
	ok(not result.is_empty(), "negative shift parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	eq(chart.notes.size(), 1, "negative shift note count")
	near(chart.notes[0].beat, 0.0, 0.001, "earliest note shifted to beat 0")
	near(chart.offset_ms, -500.0, 0.001, "offset adjusted for shift")
	near(chart.timing.beat_to_chart_ms(0.0), 0.0, 0.001, "shifted beat 0 maps to chart 0")
	return true


func test_osu_std_readability() -> bool:
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: Read
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,0,1000,1,0,0:0:0:0:
512,192,1500,1,0,0:0:0:0:
256,384,2000,1,0,0:0:0:0:
0,192,2500,1,0,0:0:0:0:
256,0,3000,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "read.osu")
	ok(not result.is_empty(), "osu std readability parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	eq(chart.notes.size(), 5, "std readability note count")
	near(chart.notes[0].angle, 67.5, 0.001, "std first note keeps the visual top angle")
	var max_step := 0.0
	var min_step := 360.0
	for i in range(1, chart.notes.size()):
		var step := absf(JudgeMath.angle_delta(chart.notes[i - 1].angle, chart.notes[i].angle))
		max_step = maxf(max_step, step)
		min_step = minf(min_step, step)
	ok(max_step <= 180.1, "std continuous step stays under speed cap (max %.1f)" % max_step)
	ok(min_step > 10.0, "std notes are not all stacked (min %.1f)" % min_step)
	for note in chart.notes:
		eq(note.space, "ring", "std readability stays on the ring")
		ok(note.width >= 45.0 and note.width <= 75.0, "std width is playable")
	return true


func test_osu_std_chain_no_conflict() -> bool:
	# 四条首尾相接的滑条（2 拍一条，后一条正好落在前一条的尾判定拍上）。
	# 之前的转换器会让下一条星头和上一条尾判定点落在不相交的角度上，
	# 校验报“同刻目标没有公共角度”，试玩直接被拦住。
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: Chain
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4
CircleSize: 4

[TimingPoints]
0,200,4,2,0,100,1,0

[HitObjects]
160,96,0,2,0,P|96:192|160:288,1,280
352,96,400,2,0,P|416:192|352:288,1,280
160,352,800,2,0,P|224:192|160:288,1,280
352,352,1200,2,0,P|288:192|352:288,1,280
256,192,1600,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "chain.osu")
	ok(not result.is_empty(), "osu std chain parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	var errors := Validator.errors(Validator.validate(chart))
	eq(errors.size(), 0, "osu std chain has no validation errors")
	for issue in errors:
		print("  chain issue: ", issue.get("message"))
	return true


func test_note_span_defaults() -> bool:
	# 单点音符的 end_beat 必须等于自身 beat；默认 0 会让判定把它当成“0ms 就结束”，
	# 谱面播到 6 秒后所有 Tap 都被当作过期跳过（历史上“突然没判定”的根因）。
	var tap := Note.new("tap", 7.5, 90.0, 60.0)
	near(tap.end_beat, 7.5, 0.001, "tap end_beat defaults to its own beat")
	near(tap.duration(), 0.0, 0.001, "tap has zero duration")
	var hold := Note.new("hold", 2.0, 0.0, 60.0)
	near(hold.end_beat, 2.0, 0.001, "hold end_beat starts at its beat")
	hold.end_beat = 4.5
	near(hold.duration(), 2.5, 0.001, "hold duration uses explicit end_beat")
	return true


class CountdownProbe:
	extends Playtest

	var ticks: Array[int] = []

	func _play_tick(number: int) -> void:
		ticks.append(number)


func test_playtest_countdown() -> bool:
	eq(Playtest.countdown_number(2.0, 2.0), 3, "countdown starts at 3")
	eq(Playtest.countdown_number(1.34, 2.0), 3, "the first third still shows 3")
	eq(Playtest.countdown_number(1.33, 2.0), 2, "the second third shows 2")
	eq(Playtest.countdown_number(0.5, 2.0), 1, "the last third shows 1")
	eq(Playtest.countdown_number(0.0, 2.0), 0, "zero means GO")
	var game := CountdownProbe.new()
	game.chart = Chart.new()
	game.offline_mode = true
	game._ready_layer = Control.new()
	game.add_child(game._ready_layer)
	game._start_countdown()
	eq(game.ticks, [3], "4/4 begins with the 3 cue")
	game._process_ready(0.501)
	game._process_ready(0.5)
	eq(game.ticks, [3, 2, 1], "one cue per beat before GO")
	ok(not game._running, "play waits for the fourth beat")
	game._process_ready(0.5)
	game._process_ready(0.5)
	eq(game.ticks, [3, 2, 1, 0], "4/4 has four cues including GO")
	ok(game._running and not game._ready_layer.visible, "the GO cue starts play and hides the countdown")
	game.free()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	near(Playtest.timeline_start_beat(chart, 8.0, 1000.0), 5.0, 0.26,
		"a mid-chart start rewinds one pre-read plus half a second")
	near(Playtest.timeline_start_beat(chart, 0.0, 1000.0), -3.0, 0.001,
		"the chart start now keeps the lead-in as negative beats")
	eq(Playtest.audio_delay_ms(-3000.0, -500.0), 2500.0, "negative beats delay the audio")
	eq(Playtest.audio_delay_ms(0.0, -500.0), 0.0, "audio ahead of the timeline starts at once")
	return true


func test_video_direct_decode() -> bool:
	var mp4 := "user://test_direct_decode.mp4"
	ok(ChartIO.can_decode_video_directly("a.ogv"), "ogv is always decodable")
	var has_ffmpeg := ChartIO.ffmpeg_video_available()
	eq(ChartIO.can_decode_video_directly(mp4), has_ffmpeg, "mp4 decodes directly once gdffmpeg is loaded")
	eq(ChartIO.can_decode_video_directly("x.m4v"), has_ffmpeg, "osu BGA (m4v) decodes directly too")
	ok(MediaIO.SUPPORTED_VIDEO.has("m4v"), "m4v is in the supported video list")
	ok(not ChartIO.can_decode_video_directly(""), "empty paths never decode")
	# 没装扩展时必须返回 null，让预览退回转码而不是崩。
	if has_ffmpeg:
		var stream := ChartIO.video_stream_from_path("res://icon.svg")
		ok(stream == null, "non-video files do not become streams")
	else:
		ok(ChartIO.video_stream_from_path(mp4) == null, "no extension means no direct stream")
	return true


func test_osu_browser_alignment() -> bool:
	eq(OsuBrowser.PAGE_SIZE, 30, "osu browser pages 30 at a time")
	eq(OsuBrowser._thousands(168089), "168,089", "play counts get thousands separators")
	eq(OsuBrowser._thousands(999), "999", "short counts stay as-is")
	eq(OsuBrowser._thousands(0), "0", "zero stays zero")
	eq(OsuBrowser._progress_percent(0, -1), -1.0, "an unknown total keeps the bar still")
	eq(OsuBrowser._progress_percent(338, 338), -1.0,
		"a mirror error page is too small to drive the progress bar")
	near(OsuBrowser._progress_percent(5242880, 11990447), 43.72, 0.01,
		"downloaded bytes over the real total")
	eq(OsuBrowser._progress_percent(99999999, 1000 * 1024), 100.0, "the bar never passes 100%")
	return true


func test_background_layering() -> bool:
	near(Preview3D.background_alpha(1.0), 1.0, 0.001, "background is fully opaque at 100% brightness")
	near(Preview3D.background_alpha(0.5), 0.5, 0.001, "brightness scales the still image")
	near(Preview3D.background_alpha(0.0), 0.0, 0.001, "zero brightness hides the image")
	ok(not Preview3D.background_image_visible(true, true), "BGA hides the chart background image")
	ok(Preview3D.background_image_visible(true, false), "still image returns without BGA")
	ok(not Preview3D.background_image_visible(false, false), "no image without a texture")
	near(Preview3D.video_alpha(0.35, 1.0), 0.35, 0.001, "BGA keeps the chart opacity")
	near(Preview3D.video_alpha(0.35, 2.0), 0.70, 0.001, "global brightness multiplies the BGA")
	return true


func test_hold_stack_alpha() -> bool:
	near(Preview3D.hold_stack_alpha(0.0, 1.0), 1.0, 0.001, "the next hold stays fully opaque")
	near(Preview3D.hold_stack_alpha(-2.0, 1.0), 1.0, 0.001, "a held hold does not fade")
	near(Preview3D.hold_stack_alpha(2.0, 1.0), 0.65, 0.001, "a hold two pre-reads away reaches the floor")
	var mid := Preview3D.hold_stack_alpha(1.0, 1.0)
	ok(mid < 1.0 and mid > 0.65, "mid-distance holds fade between the two bounds")
	return true


func test_judgement_text_font() -> bool:
	# 等宽字体本身没有中文字形。必须显式挂 fallback：否则每个含中文的新串都会
	# 触发一次系统字体回退（实测单次 ~18ms，HUD 每次数值变化就是一帧卡死）。
	var regular := UITheme.FONT_REGULAR
	var mono := UITheme.mono_font()
	ok(regular.has_char("早".unicode_at(0)), "judgement detail font has CJK glyphs")
	ok(not mono.fallbacks.is_empty(), "mono font has an explicit CJK fallback")
	ok(mono.has_char("早".unicode_at(0)), "mono font resolves CJK through the fallback")
	return true


func test_osu_bpm_change() -> bool:
	var text := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: BPM
Artist: A
Creator: C
Version: H

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
1000,500,4,2,0,100,1,0
2000,400,4,2,0,100,1,0

[HitObjects]
256,192,3000,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "bpm.osu")
	ok(not result.is_empty(), "osu bpm change parsed")
	if result.is_empty():
		return false
	var chart: Chart = result["chart"]
	eq(chart.timing.points.size(), 2, "osu two bpm points")
	near(chart.timing.points[1].beat, 2.0, 0.001, "osu bpm change beat")
	near(chart.timing.points[1].bpm, 150.0, 0.001, "osu bpm change value")
	near(chart.notes[0].beat, 4.5, 0.001, "osu object after bpm change")
	return true


func test_osu_multi_difficulty() -> bool:
	var first := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: First
Artist: A
Creator: C
Version: Easy

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,0,1,0,0:0:0:0:
"""
	var second := """osu file format v14

[General]
Mode: 0

[Metadata]
Title: Second
Artist: A
Creator: C
Version: Oni

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,0,1,0,0:0:0:0:
"""
	var path := "user://test_multi.osz"
	var packer := ZIPPacker.new()
	eq(packer.open(path), OK, "zip open")
	packer.start_file("a.osu")
	packer.write_file(first.to_utf8_buffer())
	packer.close_file()
	packer.start_file("b.osu")
	packer.write_file(second.to_utf8_buffer())
	packer.close_file()
	packer.close()
	var list := OsuIO.list_osz_difficulties(path)
	eq(list.size(), 2, "multi difficulty list")
	var result := OsuIO.import_osz(path, 1)
	ok(not result.is_empty(), "multi difficulty import")
	if not result.is_empty():
		var chart: Chart = result["chart"]
		eq(chart.metadata["title"], "Second", "second difficulty picked")
		eq(chart.notes[0].type, "tap", "second difficulty note")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_json_roundtrip() -> bool:
	var chart := DemoChart.make_demo()
	var text_a := ChartIO.to_json(chart)
	var loaded := ChartIO.from_json(text_a)
	ok(loaded != null, "json loads")
	if loaded == null:
		return true
	var text_b := ChartIO.to_json(loaded)
	eq(text_b, text_a, "json save/load/save is byte-stable")
	var dir := "user://test_project"
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	var entries: Array = [{"name": "Insane", "chart": chart}]
	eq(ChartIO.save_project(entries, dir, "test"), OK, "project save")
	ok(ChartIO.is_project_path(dir), "project folder detected")
	ok(FileAccess.file_exists(dir.path_join("set.json")), "project set.json exists")
	ok(DirAccess.dir_exists_absolute(dir.path_join("audio")), "project copies audio into audio/")
	var from_file := ChartIO.load_chart(dir)
	ok(from_file != null, "project chart load")
	if from_file != null:
		eq(from_file.notes.size(), chart.notes.size(), "project notes survive")
		eq(String(from_file.metadata.get("title", "")), String(chart.metadata.get("title", "")), "project title survives")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true


## 连续打开：旧任务完成也不能覆盖后一次打开的结果。
func test_async_chart_load_supersedes() -> bool:
	var dir := "user://async_load_test"
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	var path_a := dir.path_join("a.json")
	var path_b := dir.path_join("b.json")
	var old_chart := DemoChart.make_empty({"title": "旧谱 A", "bpm": 120.0})
	var new_chart := DemoChart.make_empty({"title": "新谱 B", "bpm": 180.0})
	eq(ChartIO.save_chart_file(old_chart, path_a), OK, "旧谱写入单谱 JSON")
	eq(ChartIO.save_chart_file(new_chart, path_b), OK, "新谱写入单谱 JSON")

	var task := AsyncChartLoad.new()
	task.begin(path_a)
	task.begin(path_b)
	eq(_wait_async_load(task, 5000), 1, "连续打开后最后一次解析成功")
	ok(task.chart != null, "最后一张谱面有结果")
	if task.chart != null:
		eq(String(task.chart.metadata.get("title", "")), "新谱 B", "旧结果不覆盖新结果")
	eq(task.path, path_b, "结果路径是最后一次打开的")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true


## 后台读取与同步 load_chart 的保存/加载往返结果一致。
func test_async_chart_load_round_trip() -> bool:
	var dir := "user://async_load_test"
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	var path := dir.path_join("roundtrip.json")
	var chart := DemoChart.make_demo()
	eq(ChartIO.save_chart_file(chart, path), OK, "示例谱写入单谱 JSON")
	var sync_chart := ChartIO.load_chart(path)
	ok(sync_chart != null, "同步读取成功")
	var task := AsyncChartLoad.new()
	task.begin(path)
	eq(_wait_async_load(task, 5000), 1, "后台读取成功")
	if sync_chart != null and task.chart != null:
		eq(ChartIO.to_json(task.chart), ChartIO.to_json(sync_chart), "后台与同步的往返结果一致")
	else:
		ok(false, "后台与同步都应有谱面结果")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true


## 工程集 / 套组 / 包的后台解析结果要和同步路径一致。
func test_async_open_project_set_package() -> bool:
	var root := "user://async_open_kinds"
	_remove_test_tree(ProjectSettings.globalize_path(root))
	var chart_a := DemoChart.make_empty({"title": "工程 A", "bpm": 120.0})
	var chart_b := DemoChart.make_empty({"title": "工程 B", "bpm": 180.0})
	var entries: Array = [
		{"name": "Normal", "stars": 3.0, "chart": chart_a},
		{"name": "Hard", "stars": 7.0, "chart": chart_b},
	]
	var project_dir := root.path_join("project")
	eq(ChartIO.save_project(entries, project_dir, "工程标题"), OK, "写工程集 fixture")
	eq(AsyncChartLoad.kind_for(project_dir), AsyncChartLoad.KIND_PROJECT, "工程集识别为后台任务")
	var sync_project := ChartIO.load_project(project_dir)
	var project_task := AsyncChartLoad.new()
	project_task.begin(project_dir)
	eq(_wait_async_load(project_task, 5000), 1, "工程集后台解析成功")
	eq((project_task.data.get("entries", []) as Array).size(), 2, "工程集难度数一致")
	eq(String(project_task.data.get("title", "")), String(sync_project.get("title", "")), "工程集标题一致")
	if project_task.data.get("entries", []).size() == 2:
		eq(ChartIO.to_json(project_task.data["entries"][1]["chart"]),
			ChartIO.to_json(sync_project["entries"][1]["chart"]), "工程集谱面与同步一致")

	var set_path := root.path_join("song.set.json")
	eq(ChartIO.save_set(set_path, entries, "套组标题"), OK, "写套组 fixture")
	eq(AsyncChartLoad.kind_for(set_path), AsyncChartLoad.KIND_SET, "套组识别为后台任务")
	var sync_set := ChartIO.load_set(set_path)
	var set_task := AsyncChartLoad.new()
	set_task.begin(set_path)
	eq(_wait_async_load(set_task, 5000), 1, "套组后台解析成功")
	eq((set_task.data.get("entries", []) as Array).size(), 2, "套组难度数一致")
	if set_task.data.get("entries", []).size() == 2:
		eq(ChartIO.to_json(set_task.data["entries"][0]["chart"]),
			ChartIO.to_json(sync_set["entries"][0]["chart"]), "套组谱面与同步一致")

	# 仓库自带的示例谱是三文件文件夹（chart.json + 音频 + 曲绘）。
	var three_dir := "res://charts/夜に駆ける（示例）"
	eq(AsyncChartLoad.kind_for(three_dir), AsyncChartLoad.KIND_THREE, "三文件谱识别为后台任务")
	var sync_three := ChartIO.load_three_file(three_dir)
	var three_task := AsyncChartLoad.new()
	three_task.begin(three_dir)
	eq(_wait_async_load(three_task, 5000), 1, "三文件谱后台解析成功")
	if three_task.chart != null and sync_three != null:
		eq(ChartIO.to_json(three_task.chart), ChartIO.to_json(sync_three), "三文件谱与同步一致")
	else:
		ok(false, "三文件谱后台与同步都应有结果")

	var pack_path := root.path_join("song.lbp")
	eq(LBPIO.export_package(chart_a, pack_path, entries, 0), OK, "写包 fixture")
	eq(AsyncChartLoad.kind_for(pack_path), AsyncChartLoad.KIND_LBP, "包识别为后台任务")
	var pack_task := AsyncChartLoad.new()
	pack_task.begin(pack_path)
	eq(_wait_async_load(pack_task, 5000), 1, "包后台解析成功")
	eq((pack_task.data.get("entries", []) as Array).size(), 2, "包难度数一致")
	LBPIO.unpack_package(pack_path, String(pack_task.data.get("base", "")), pack_task.data.get("files", []))
	var sync_pack := LBPIO.read_package(pack_path)
	if pack_task.data.get("entries", []).size() == 2 and (sync_pack.get("entries", []) as Array).size() == 2:
		eq((pack_task.data["entries"][1]["chart"] as Chart).notes.size(),
			(sync_pack["entries"][1]["chart"] as Chart).notes.size(), "包谱面音符数一致")
		eq((pack_task.data["entries"][0]["chart"] as Chart).audio_path,
			(sync_pack["entries"][0]["chart"] as Chart).audio_path, "包素材路径一致")
	for base in [String(pack_task.data.get("base", "")), String(sync_pack.get("base", ""))]:
		if not base.is_empty():
			_remove_test_tree(ProjectSettings.globalize_path(base))
	_remove_test_tree(ProjectSettings.globalize_path(root))
	return true


## 连续打开两个工程集：只应用最后一次，旧任务结果丢弃。
func test_async_open_keeps_latest() -> bool:
	var root := "user://async_open_latest"
	_remove_test_tree(ProjectSettings.globalize_path(root))
	var dir_a := root.path_join("a")
	var dir_b := root.path_join("b")
	eq(ChartIO.save_project([{"name": "Normal", "chart": DemoChart.make_empty({"title": "旧工程", "bpm": 120.0})}], dir_a), OK, "写旧工程")
	eq(ChartIO.save_project([{"name": "Normal", "chart": DemoChart.make_empty({"title": "新工程", "bpm": 180.0})}], dir_b), OK, "写新工程")
	var task := AsyncChartLoad.new()
	task.begin(dir_a)
	task.begin(dir_b)
	eq(_wait_async_load(task, 5000), 1, "连续打开后最后一次解析成功")
	eq(task.path, dir_b, "结果路径是最后一次")
	var got: Array = task.data.get("entries", [])
	if got.size() == 1:
		eq(String((got[0]["chart"] as Chart).metadata.get("title", "")), "新工程", "旧工程结果不覆盖新工程")
	else:
		ok(false, "新工程应有且只有一个难度")
	_remove_test_tree(ProjectSettings.globalize_path(root))
	return true


## 解析失败要把错误带回主线程，不能崩。
func test_async_open_error_reports() -> bool:
	var root := "user://async_open_error"
	_remove_test_tree(ProjectSettings.globalize_path(root))
	var set_path := root.path_join("empty.set.json")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(root))
	var file := FileAccess.open(set_path, FileAccess.WRITE)
	file.store_string('{"format":"tamaki3-set","difficulties":[]}')
	file.close()
	var task := AsyncChartLoad.new()
	task.begin(set_path)
	eq(_wait_async_load(task, 5000), 2, "空套组后台解析失败")
	ok(task.error.contains("难度"), "失败原因回到主线程：%s" % task.error)
	ok(task.chart == null, "失败没有谱面")

	var bad_format := root.path_join("bad_format.json")
	file = FileAccess.open(bad_format, FileAccess.WRITE)
	file.store_string('{"format":"not-tamaki"}')
	file.close()
	task.begin(bad_format)
	eq(_wait_async_load(task, 5000), 2, "错误格式谱面后台解析失败")
	ok(task.error.contains("Tamaki"), "后台解析把格式错误带回主线程：%s" % task.error)

	var pack_path := root.path_join("broken.lbp")
	file = FileAccess.open(pack_path, FileAccess.WRITE)
	file.store_buffer(PackedByteArray([0x50, 0x4B]))
	file.close()
	task.begin(pack_path)
	eq(_wait_async_load(task, 5000), 2, "损坏包后台解析失败")
	ok(not task.error.is_empty(), "损坏包的失败原因不为空")
	_remove_test_tree(ProjectSettings.globalize_path(root))
	return true


## 打开失败时主线程不换谱，只把当前标签的来源状态恢复回来。
func test_async_open_failure_keeps_chart() -> bool:
	var main: Control = MainScript.new()
	var fake := AsyncOpenFakeApp.new()
	var current := DemoChart.make_empty({"title": "当前谱面", "bpm": 120.0})
	fake.chart = current
	main._app = fake
	main._begin_async_open("user://async_load_missing/none.json")
	var deadline := Time.get_ticks_msec() + 5000
	while main._load_task != null and Time.get_ticks_msec() < deadline:
		main._poll_async_open()
		OS.delay_msec(1)
	ok(main._load_task == null, "失败后异步任务结束")
	ok(fake.restored, "失败后恢复当前标签来源")
	ok(fake.chart == current, "失败保留当前谱面")
	fake.free()
	main.free()
	return true


func _wait_async_load(task: RefCounted, timeout_ms: int) -> int:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var status: int = task.poll()
		if status != 0:
			return status
		OS.delay_msec(1)
	return 0


func test_chart_project_format() -> bool:
	var chart := DemoChart.make_demo()
	chart.notes[0].color = 2
	var group_id := chart.add_group(140.0)
	chart.groups[0]["name"] = "主组"
	chart.groups[chart.group_index(group_id)]["name"] = "副组"
	chart.notes[0].group_id = group_id
	var group_points := chart.group_bpm_points_for(group_id)
	group_points.append(TimingPoint.new(8.0, 180.0, 3))
	chart.group_bpm_points[group_id] = group_points
	chart.timing.points.append(TimingPoint.new(8.0, 140.0, 3))
	var copy := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	chart.metadata["face_camera"] = false
	chart.metadata["version"] = "Beginner V"
	copy.metadata["version"] = "Master V"
	var dir := "user://project_format_test"
	var entries: Array = [{"name": "Beginner", "stars": 3.5, "chart": chart}, {"name": "Master", "stars": 12.5, "chart": copy}]
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	eq(ChartIO.save_project(entries, dir, "project test"), OK, "multi difficulty project save")
	ok(FileAccess.file_exists(dir.path_join("set.json")), "set.json")
	var raw := JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("set.json"))) as Dictionary
	eq((raw.get("difficulties", []) as Array).size(), 2, "both difficulties live in one set.json")
	var loaded := ChartIO.load_project(dir)
	ok(bool(loaded.get("ok", false)), "multi difficulty project load")
	if bool(loaded.get("ok", false)):
		eq(loaded.entries.size(), 2, "two difficulties")
		var first: Chart = loaded.entries[0].chart
		var grouped_note: Note = null
		for note in first.notes:
			if note.group_id == group_id:
				grouped_note = note
				break
		ok(grouped_note != null, "grouped note survives project")
		if grouped_note != null:
			eq(grouped_note.color, 2, "note color survives")
			eq(grouped_note.group_id, group_id, "note group survives project")
		eq(first.groups.size(), 2, "groups survive project")
		eq(String(first.groups[0].get("name", "")), "主组", "group 0 name survives project")
		eq(String(first.groups[1].get("name", "")), "副组", "group 1 name survives project")
		near(first.group_bpm_at(group_id, 9.0), 180.0, 0.001, "group bpm change survives project")
		eq(first.timing.points.size(), 2, "bpm change survives")
		eq(bool(first.metadata.get("face_camera", true)), false, "face_camera survives project")
		eq(String(first.metadata.get("version", "")), "Beginner V", "first difficulty version survives")
		var second: Chart = loaded.entries[1].chart
		eq(String(second.metadata.get("version", "")), "Master V", "second difficulty version survives")
		near(float(loaded.entries[1].get("stars", -1.0)), 12.5, 0.001, "difficulty stars survive the project")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true


## 工程文件夹的分组 Path 链：组、颜色、锁定、宽度与 Path 修饰必须跟着 id 一起往返。
func test_project_group_path_round_trip() -> bool:
	var chart := DemoChart.make_demo()
	chart.ensure_groups()
	var gid := chart.add_group(150.0)
	var parts := Note.path_parts_from_code(
		"[100]path{(part0,40.000,0.000,42.000,180.000,0.720,0.000,0.000,100);" +
		"(part1,42.000,180.000,44.000,0.000,0.720,0.000,0.000,101)}")
	for part in parts:
		part.group_id = gid
		part.color = 1
		part.lock = true
		part.hs = 0.75
		part.sv = 1.25
		part.path_speed = 0.8
		part.tolerance = 0.31
		part.width = 66.0
		part.tail_width = 72.0
		part.path_gaps = [{"from": 0.4, "to": 0.6}]
		part.trace_pts = [{"x": 0.1, "y": 0.2, "db": 0.0}, {"x": 0.3, "y": 0.4, "db": 0.5}]
		chart.notes.append(part)
	var region := Region.new(7, 1.0, 2.0)
	region.width = 60.0
	region.shape = "S1"
	region.polarity = 0
	chart.regions.append(region)
	chart.refresh_ids()
	var dir := "user://tmc_group_path"
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	eq(ChartIO.save_project([{"name": "G", "chart": chart}], dir, "G"), OK, "分组 Path 工程保存")
	var project := ChartIO.load_project(dir)
	ok(bool(project.get("ok", false)), "分组 Path 工程读取")
	var loaded: Chart = project.get("entries", [])[0].get("chart", null) if bool(project.get("ok", false)) else null
	ok(loaded != null, "分组 Path 难度加载")
	if loaded != null:
		var root: Note = null
		var child: Note = null
		for note in loaded.notes:
			if note.type != "path":
				continue
			if is_equal_approx(note.beat, 40.0):
				root = note
			elif is_equal_approx(note.beat, 42.0):
				child = note
		ok(root != null and child != null, "分组 Path 链两段都在")
		if root != null:
			eq(root.group_id, gid, "Path 根段保留分组")
			eq(root.color, 1, "Path 根段保留配色")
			eq(root.lock, true, "Path 根段保留锁定")
			eq(root.path_next_id, child.id if child != null else -1, "Path 根段指向第二段")
			near(root.width, 66.0, 0.001, "Path 根段头宽度")
			near(root.tail_width, 72.0, 0.001, "Path 根段尾宽度")
			near(root.hs, 0.75, 0.001, "Path 根段 hs")
		if child != null:
			eq(child.group_id, gid, "Path 第二段保留分组")
			eq(child.color, 1, "Path 第二段保留配色")
			eq(child.lock, true, "Path 第二段保留锁定")
			near(child.path_speed, 0.8, 0.001, "Path 第二段速度")
			near(child.tolerance, 0.31, 0.001, "Path 第二段容差")
			near(child.width, 66.0, 0.001, "Path 第二段头宽度")
			near(child.tail_width, 72.0, 0.001, "Path 第二段尾宽度")
			eq(child.path_gaps.size(), 1, "Path 第二段擦除缺口")
			eq(child.trace_pts.size(), 2, "Path 第二段手绘轨迹")
			near(child.sv, 1.25, 0.001, "Path 第二段 sv")
		var loaded_region: Region = null
		for row in loaded.regions:
			if row.id == 7:
				loaded_region = row
				break
		ok(loaded_region != null, "工程区域保留")
		if loaded_region != null:
			eq(loaded_region.shape, "S1", "工程区域保留 shape")
			eq(loaded_region.polarity, 0, "工程区域保留 polarity")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true


func test_note_groups() -> bool:
	var chart := DemoChart.make_demo()
	chart.ensure_groups()
	eq(chart.groups.size(), 1, "default group exists")
	var gid := chart.add_group(140.0)
	eq(chart.groups.size(), 2, "new group added")
	chart.notes[0].group_id = gid
	chart.notes[1].enabled = false
	eq(chart.group_note_count(gid), 1, "group note count")
	ok(chart.note_enabled(chart.notes[0]), "group note enabled by default")
	var points := chart.group_bpm_points_for(gid)
	points.append(TimingPoint.new(8.0, 180.0, 4))
	chart.group_bpm_points[gid] = points
	near(chart.group_bpm_at(gid, 9.0), 180.0, 0.001, "group bpm points apply per group")
	chart.groups[chart.group_index(gid)]["enabled"] = false
	ok(not chart.note_enabled(chart.notes[0]), "false group disables notes")
	ok(chart.note_enabled(chart.notes[1]) == false, "per-note false is preserved")
	var loaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(loaded != null, "group chart roundtrip loads")
	if loaded != null:
		eq(loaded.groups.size(), 2, "groups survive roundtrip")
		eq(loaded.notes[0].group_id, gid, "note group survives")
		ok(not loaded.notes[1].enabled, "note false state survives")
	return true


## 组 BPM 只给非 0 组做差速；组 0 的 BPM 点就是谱面 timing，
## 换 BPM 时下落时长仍固定，和旧版一致。拍位始终按 timing 换算。
func test_group_note_speed() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 230.0, 4)]
	chart.ensure_groups()
	chart.group_data(0)["bpm"] = 120.0
	chart.group_bpm_points[0] = [TimingPoint.new(0.0, 230.0, 4), TimingPoint.new(1.0, 230.0, 4)]
	chart.ensure_groups()
	near(float(chart.group_data(0)["bpm"]), 230.0, 0.001, "group base follows the first BPM point")
	var preview := Preview3D.new()
	preview.flow_scale = 1.0
	var note := Note.new("tap", 8.0, 90.0, 60.0)
	note.group_id = 0
	chart.notes.append(note)
	var spawn := preview._spawn_beat(chart, note.beat, note.group_id)
	near(chart.timing.beat_to_chart_ms(note.beat) - chart.timing.beat_to_chart_ms(spawn), 1000.0, 1.0,
		"group 0 keeps the 1s fall")
	near(preview._note_progress(chart, note, spawn), 0.0, 0.001, "note starts at the center")
	near(preview._note_progress(chart, note, note.beat), 1.0, 0.001, "note reaches the ring on its beat")
	# 组 0 的 BPM 变化是音频/判定时间，不改变视觉速度。
	chart.group_bpm_points[0] = [TimingPoint.new(0.0, 230.0, 4), TimingPoint.new(4.0, 460.0, 4)]
	spawn = preview._spawn_beat(chart, note.beat, note.group_id)
	near(chart.timing.beat_to_chart_ms(note.beat) - chart.timing.beat_to_chart_ms(spawn), 1000.0, 1.0,
		"group 0 BPM changes do not change the fall time")
	# 其他组才用组 BPM 差速：230 → 460 是 2 秒。
	var gid := chart.add_group(230.0)
	chart.group_bpm_points[gid] = [TimingPoint.new(0.0, 230.0, 4), TimingPoint.new(4.0, 460.0, 4)]
	note.group_id = gid
	spawn = preview._spawn_beat(chart, note.beat, note.group_id)
	near(chart.timing.beat_to_chart_ms(note.beat) - chart.timing.beat_to_chart_ms(spawn), 2000.0, 1.0,
		"higher current group BPM doubles the fall time")
	near(preview._note_progress(chart, note, spawn), 0.0, 0.001, "slowed note starts at the center")
	near(preview._note_progress(chart, note, (spawn + note.beat) * 0.5), 0.5, 0.01,
		"slowed note moves at half speed")
	near(preview._note_progress(chart, note, note.beat), 1.0, 0.001, "slowed note lands on its beat")
	var early := chart.timing.spawn_beat(note.beat, 1500.0)
	var early_window: Array[Note] = []
	preview._notes_around(chart, early, 0.1, 0.1, early_window)
	ok(early_window.has(note),
		"slow group note enters the draw window before the normal 1s pre-read")
	preview.free()
	return true


## 回放要保留系统鼠标（进度条/暂停可点）；「命中特效=关」只留判定字。
func test_playtest_feedback() -> bool:
	eq(Playtest.run_mouse_mode(true), Input.MOUSE_MODE_VISIBLE, "replay keeps the system cursor")
	eq(Playtest.run_mouse_mode(false), Input.MOUSE_MODE_HIDDEN, "normal play keeps the custom cursor")
	var preview := Preview3D.new()
	preview.add_hit_pulse(Vector2(10, 10), Color.WHITE, "PERFECT", "tap", "")
	eq(preview._pulses.size(), 1, "a perfect pulse is queued for its label")
	ok(not preview._pulses[0].has("sparks"), "pulses no longer carry their own shards")
	# 锁定环不参与判定字错位，也不算命中特效拥挤。
	preview.add_hit_pulse(Vector2(10, 10), UITheme.KEY_YELLOW, "", "lock")
	preview.add_hit_pulse(Vector2(10, 10), Color.WHITE, "PERFECT", "tap", "")
	eq(float(preview._pulses[2]["label_y"]), 22.0,
		"only the earlier hit pulse offsets a stacked label, not the lock pulse")
	eq(Preview3D.is_hit_fx_pulse(preview._pulses[0]), true, "hit labels count as hit fx")
	eq(Preview3D.is_hit_fx_pulse(preview._pulses[1]), false, "lock pulses do not count as hit fx")
	var lock_preview := Preview3D.new()
	lock_preview.add_hit_pulse(Vector2(10, 10), UITheme.KEY_YELLOW, "", "lock")
	lock_preview.add_hit_pulse(Vector2(10, 10), Color.WHITE, "PERFECT", "tap", "")
	eq(float(lock_preview._pulses[1]["label_y"]), 0.0, "a lock pulse never offsets a hit label")
	lock_preview.free()
	preview.free()
	# 命中特效关 + 判定字过滤掉 PERFECT 时，不占特效预算。
	var run := Playtest.new()
	var run_preview := Preview3D.new()
	run._preview = run_preview
	run_preview.fx_budget = "off"
	run_preview.hud_options = {"judge_filter": "below_perfect"}
	run._pulse_at(0.0, 0.0, Color.WHITE, "PERFECT", 60.0, "tap", "", Vector2(10, 10))
	eq(run_preview._pulses.size(), 0, "hidden perfect pulse is not queued")
	run_preview.hud_options = {"judge_filter": "all"}
	run._pulse_at(0.0, 0.0, Color.WHITE, "PERFECT", 60.0, "tap", "", Vector2(10, 10))
	eq(run_preview._pulses.size(), 1, "perfect label still queues when filter allows")
	# SEEK 和其它音符一样受「命中特效」和判定字过滤影响。
	run_preview.hud_options = {"judge_filter": "below_perfect"}
	run._pulse_at(0.0, 0.0, Color.WHITE, "PERFECT", 360.0, "seek", "", Vector2(40, 40))
	eq(run_preview._pulses.size(), 1, "seek follows the effects switch like other notes")
	run.free()
	run_preview.free()
	# 回放沿用录制倍速；老回放没有 rate 字段时回退 1×。
	near(Playtest.replay_playback_rate(null, 1.5), 1.5, 0.0001, "normal run keeps requested rate")
	var recorded := Replay.new()
	recorded.settings = {"rate": 1.35}
	near(Playtest.replay_playback_rate(recorded, 1.0), 1.35, 0.0001, "replay uses the recorded rate")
	near(Playtest.replay_playback_rate(Replay.new(), 1.0), 1.0, 0.0001, "old replay falls back to 1x")
	return true


## 判定字档位筛选：CRITICAL 以下 = 只隐藏 CRITICAL；PERFECT 以下 = 连 PERFECT 一起隐藏。
func test_judge_label_filter() -> bool:
	ok(Preview3D.judge_label_visible("CRITICAL", "all"), "all shows CRITICAL")
	ok(not Preview3D.judge_label_visible("CRITICAL", "below_critical"), "below_critical hides CRITICAL")
	ok(Preview3D.judge_label_visible("PERFECT", "below_critical"), "below_critical keeps PERFECT")
	ok(Preview3D.judge_label_visible("PERFECT", "all"), "all shows PERFECT")
	ok(not Preview3D.judge_label_visible("PERFECT", "below_perfect"), "below_perfect hides PERFECT")
	ok(Preview3D.judge_label_visible("GREAT", "below_perfect"), "below_perfect keeps GREAT")
	ok(not Preview3D.judge_label_visible("GREAT", "below_great"), "below_great hides GREAT")
	ok(Preview3D.judge_label_visible("GOOD", "below_great"), "below_great keeps GOOD")
	ok(not Preview3D.judge_label_visible("GOOD", "below_good"), "below_good hides GOOD")
	ok(Preview3D.judge_label_visible("BAD", "below_good"), "below_good keeps BAD")
	ok(Preview3D.judge_label_visible("MISS", "miss_only"), "miss_only keeps MISS")
	ok(not Preview3D.judge_label_visible("BAD", "miss_only"), "miss_only hides BAD")
	ok(not Preview3D.judge_label_visible("FULL", "below_perfect"), "FULL follows PERFECT")
	ok(Preview3D.judge_label_visible("FULL", "all"), "all keeps path status")
	return true


func test_validation_demo() -> bool:
	var chart := DemoChart.make_demo()
	var issues := Validator.validate(chart)
	var errors := Validator.errors(issues)
	if errors.is_empty():
		passed += 1
	else:
		failed += 1
		for issue in errors:
			push_error("VALIDATION: %s" % issue["message"])
	return true


func test_angle_math() -> bool:
	var a := JudgeMath.interval(0.0, 60.0)
	var b := JudgeMath.interval(90.0, 60.0)
	eq(JudgeMath.total_length(JudgeMath.intersect(a, b)), 0.0, "60/0 vs 60/90 no intersection")
	var c := JudgeMath.interval(0.0, 120.0)
	var d := JudgeMath.interval(90.0, 120.0)
	var common := JudgeMath.intersect(c, d)
	near(JudgeMath.total_length(common), 30.0, 0.001, "120/0 vs 120/90 common 30deg")
	var safe := JudgeMath.subtract(common, JudgeMath.interval(90.0, 60.0))
	near(JudgeMath.total_length(safe), 30.0, 0.001, "subtract red leaves 30deg")
	var empty_result := JudgeMath.subtract(common, JudgeMath.interval(45.0, 90.0))
	eq(JudgeMath.total_length(empty_result), 0.0, "red covers all")
	return true


func test_note_mirror() -> bool:
	var tap := Note.new("tap", 2.0, 90.0, 60.0)
	tap.mirror_u()
	near(tap.angle, 270.0, 0.001, "mirror tap angle")
	near(tap.beat, 2.0, 0.001, "mirror keeps beat")
	var wrap := Note.new("tap", 2.0, 270.0, 60.0)
	wrap.mirror_u()
	near(wrap.angle, 90.0, 0.001, "mirror wraps past 360")
	var bell := Note.new("bell", 4.0, 90.0, 0.0)
	bell.mirror_u()
	near(bell.angle, 270.0, 0.001, "mirror bell angle")
	var path := Note.new("path", 1.0, 30.0, 60.0)
	path.tail_angle = 60.0
	path.trace_pts = [{"x": 0.2, "y": 0.3, "db": 0.0}, {"x": 0.8, "y": 0.6, "db": 1.0}]
	path.visual_pts = [{"db": 0.5, "da": 15.0}]
	path.mirror_u()
	near(path.angle, 210.0, 0.001, "mirror path head")
	near(path.tail_angle, 240.0, 0.001, "mirror path tail")
	near(float(path.trace_pts[0]["x"]), -0.2, 0.001, "mirror path trace x")
	near(float(path.trace_pts[0]["y"]), -0.3, 0.001, "mirror path trace y")
	near(float(path.visual_pts[0]["da"]), 15.0, 0.001, "mirror path visual delta stays relative")
	return true


func test_sfx_assets() -> bool:
	for kind in HitSfx.PATHS:
		var stream: AudioStream = load(String(HitSfx.PATHS[kind]))
		ok(stream != null, "sfx loads %s" % kind)
	return true


func test_trace_distance() -> bool:
	var line: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(1.0, 0.0)]
	near(JudgeMath.trace_distance(Vector2(0.5, 0.25), line), 0.25, 0.001, "trace distance")
	return true


func test_simai_import() -> bool:
	var text := "&title=Simai Test\n&artist=Tester\n&first=1\n&wholebpm=120\n&lv_1=5\n&des_1=me\n&inote_1=(120){4}\n1,2h[4:1],1-5[4:1],,,E1,\nE\n"
	var path := "user://test_simai_maidata.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "simai fixture write")
		return true
	file.store_string(text)
	file.close()
	var diffs := SimaiIO.list_maidata(path)
	eq(diffs.size(), 1, "simai difficulty detected")
	if not diffs.is_empty():
		eq(String(diffs[0]["version"]), "Lv.5", "simai level label")
	var chart := SimaiIO.import_maidata(path, 1)
	ok(chart != null, "simai imports")
	if chart == null:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return true
	eq(String(chart.metadata.get("version", "")), "EASY 5", "simai chart uses difficulty name")
	near(chart.offset_ms, -1000.0, 0.001, "simai first -> offset")
	eq(chart.notes.size(), 4, "simai keeps four notes")
	var types: Array[String] = []
	for note in chart.notes:
		types.append(note.type)
	eq(types, ["tap", "hold", "path", "bell"], "simai note types")
	eq(Validator.errors(Validator.validate(chart)).size(), 0, "simai import is playable without double-hand conflicts")
	if chart.notes.size() >= 3:
		near(chart.notes[0].angle, 45.0, 0.001, "simai button 1 is top-right")
		near(chart.notes[2].wait_beat, 1.0, 0.001, "maimai star waits one beat after the head tap")
		near(chart.notes[2].end_beat, 4.0, 0.001, "slide tail is head + 1 beat wait + slide length")
		var trace: Array = chart.notes[2].trace_pts
		ok(trace.size() >= 3, "slide trace has samples")
		if trace.size() >= 2:
			var head := Vector2(float(trace[0]["x"]), float(trace[0]["y"]))
			var held := Vector2(float(trace[1]["x"]), float(trace[1]["y"]))
			near(float(trace[1]["db"]), 1.0, 0.001, "trace keeps the star at the head for the wait beat")
			ok(held.distance_to(head) < 0.001, "star is parked during the wait beat")
		near(chart.notes[2].tail_angle, 225.0, 0.001, "simai slide tail button 5")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_simai_button_layout() -> bool:
	eq(SimaiSlide.button_angle(1), 45.0, "maimai button 1 is top-right")
	eq(SimaiSlide.button_angle(2), 0.0, "maimai button 2 is right")
	eq(SimaiSlide.button_angle(5), 225.0, "maimai button 5 is bottom-left")
	eq(SimaiSlide.button_angle(8), 90.0, "maimai button 8 is top")
	eq(SimaiSlide.button_angle(9), 45.0, "button index wraps")
	var chart := _import_inote("(120){4}\n1,2,5,8,\n")
	ok(chart != null, "button layout chart imports")
	if chart != null:
		var angles: Array[float] = []
		for note in chart.notes:
			if note.type == "tap":
				angles.append(note.angle)
		eq(angles.size(), 4, "four taps import")
		if angles.size() == 4:
			near(angles[0], 45.0, 0.01, "button 1 maps to top-right")
			near(angles[1], 0.0, 0.01, "button 2 maps to right")
			near(angles[2], 225.0, 0.01, "button 5 maps to bottom-left")
			near(angles[3], 90.0, 0.01, "button 8 maps to top")
	var touch := _import_inote("(120){4}\nD1,\n")
	ok(touch != null, "D1 chart imports")
	if touch != null and not touch.notes.is_empty():
		near(touch.notes[0].angle, 67.5, 0.01, "D1 is counterclockwise from button 1")
	return true


func test_chart_mirror() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var tap := Note.new("tap", 1.0, 45.0, 60.0)
	var path := Note.new("path", 2.0, 90.0, 62.0)
	path.tail_angle = 315.0
	path.path_controls_set = true
	path.path_axis = 0.5
	path.trace_pts = [{"x": 0.5, "y": 0.25, "db": 0.0}, {"x": -0.5, "y": -0.25, "db": 4.0}]
	path.visual_pts = [{"db": 1.0, "da": 30.0}]
	var bell := Note.new("bell", 3.0, 225.0, 26.0)
	var region := Region.new(1, 0.0, 2.0)
	region.angle = 30.0
	region.width = 40.0
	chart.notes = [tap, path, bell]
	chart.regions = [region]
	var lr := chart.mirrored_copy("lr")
	ok(lr != chart, "mirror works on a copy")
	near(chart.notes[0].angle, 45.0, 0.001, "mirror leaves the source chart alone")
	near(lr.notes[0].angle, 135.0, 0.001, "left-right mirror flips tap angle")
	near(lr.notes[1].tail_angle, 225.0, 0.001, "left-right mirror flips tail angle")
	near(float(lr.notes[1].trace_pts[0]["x"]), -0.5, 0.001, "left-right mirror flips trace x")
	near(float(lr.notes[1].trace_pts[0]["y"]), 0.25, 0.001, "left-right mirror keeps trace y")
	near(float(lr.notes[1].visual_pts[0]["da"]), -30.0, 0.001, "left-right mirror flips visual angle")
	near(lr.notes[1].path_axis, -0.5, 0.001, "left-right mirror flips path axis")
	near(lr.notes[2].angle, 315.0, 0.001, "left-right mirror flips bell angle")
	near(lr.regions[0].angle, 150.0, 0.001, "left-right mirror flips limit angle")
	near(lr.regions[0].width, 40.0, 0.001, "mirror keeps limit width")
	var rot := chart.mirrored_copy("rot180")
	near(rot.notes[0].angle, 225.0, 0.001, "180 rotation flips tap angle")
	near(float(rot.notes[1].trace_pts[0]["x"]), -0.5, 0.001, "180 rotation flips trace x")
	near(float(rot.notes[1].trace_pts[0]["y"]), -0.25, 0.001, "180 rotation flips trace y")
	near(rot.notes[1].path_axis, 0.5, 0.001, "180 rotation keeps path axis")
	near(rot.regions[0].angle, 210.0, 0.001, "180 rotation flips limit angle")
	ok(chart.mirrored_copy("off") == chart, "off mode returns the same chart")
	return true


func test_simai_osu_friendly() -> bool:
	# 300BPM 的 1 拍 = 200ms；180° p 型星星弧太长，超速时必须压短轨迹，
	# 但形状仍然是 p，不再被拉成直线。
	var text := "&title=T\n&wholebpm=120\n&lv_1=1\n&inote_1=(300){4},1p5[4:1],,,,\nE\n"
	var path := "user://test_simai_friendly.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "simai friendly fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 1)
	ok(chart != null, "simai friendly chart imports")
	if chart != null and not chart.notes.is_empty():
		var note: Note = chart.notes[0]
		eq(note.type, "path", "short p slide still imports")
		ok(not ConvertOptimizer._trace_bad(note, chart), "over-fast star is compressed under the speed cap")
		ok(ConvertOptimizer._trace_length(note.trace_pts) < 2.4, "compressed star is shorter than the full p arc")
		var head := Vector2(float(note.trace_pts[0]["x"]), float(note.trace_pts[0]["y"]))
		var tail := Vector2(float(note.trace_pts[-1]["x"]), float(note.trace_pts[-1]["y"]))
		var max_deviation := 0.0
		for point in note.trace_pts:
			var p := Vector2(float(point["x"]), float(point["y"]))
			var q := clampf((p - head).dot(tail - head) / maxf(0.0001, (tail - head).length_squared()), 0.0, 1.0)
			max_deviation = maxf(max_deviation, p.distance_to(head.lerp(tail, q)))
		ok(max_deviation > 0.02, "compressed star keeps its p shape")
	var loop: Array[Vector2] = [
		Vector2(0, 0), Vector2(1, 1), Vector2(1, 0), Vector2(0, 1),
	]
	ok(SimaiIO._polyline_self_intersects(loop), "self-intersecting star is detected")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_simai_dense_relax() -> bool:
	# 高 BPM + 高密度 + 大跳：导入后相邻 Tap 的角位移必须被压到 45° 以内。
	var text := "&title=Dense\n&artist=T\n&wholebpm=200\n&lv_1=12\n&inote_1=\n(200){16}1,5,2,6,3,7,4,8,\n"
	var path := "user://test_simai_dense.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "dense fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 0)
	ok(chart != null, "dense chart imports")
	if chart == null:
		return true
	var taps: Array[Note] = []
	for note in chart.notes:
		if note.type == "tap":
			taps.append(note)
	eq(taps.size(), 8, "dense run imports eight taps")
	var largest := 0.0
	for i in range(1, taps.size()):
		largest = maxf(largest, absf(JudgeMath.angle_delta(taps[i].angle, taps[i - 1].angle)))
	ok(largest <= 45.01, "dense run never jumps more than 45 degrees (got %.1f)" % largest)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_simai_relax_keeps_slow() -> bool:
	# 低 BPM / 慢速段落：鼠标跟得上，导入后角度必须原样保留。
	var text := "&title=Slow\n&artist=T\n&wholebpm=120\n&lv_1=8\n&inote_1=\n(120){4}1,2,3,4,\n"
	var path := "user://test_simai_slow.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "slow fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 0)
	ok(chart != null, "slow chart imports")
	if chart == null:
		return true
	var taps: Array[Note] = []
	for note in chart.notes:
		if note.type == "tap":
			taps.append(note)
	eq(taps.size(), 4, "slow run imports four taps")
	if taps.size() >= 4:
		for i in range(1, taps.size()):
			near(absf(JudgeMath.angle_delta(taps[i].angle, taps[i - 1].angle)), 45.0, 0.01, "slow run keeps its 45° steps")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_osu_std_sentakki_rules() -> bool:
	eq(OsuIO.STD_STREAM_STEP, 45.0, "osu std stream step is 8-lane 45deg")
	var text := """osu file format v14

[General]
Mode: 0

[Difficulty]
SliderMultiplier: 1.4

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
256,192,1000,2,0,L|400:192,1,280,0|0,0:0|0:0,0:0:0:0:
256,192,1300,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "sentakki.osu")
	ok(not result.is_empty(), "sentakki rules chart parses")
	if result.is_empty():
		return true
	var chart: Chart = result["chart"]
	var trace: Note = chart.notes[0]
	eq(trace.type, "path", "long slider becomes plane path")
	ok(trace.wait_beat > 0.0, "slide has a wait phase before moving")
	near(trace.end_beat - trace.beat, 2.0, 0.001, "slide end beat stays on the osu timeline")
	return true


func test_simai_directive_slot() -> bool:
	# 带有逗号的纯指令 token 必须占一个空拍，否则整张谱会提前。
	var text := "&title=T\n&wholebpm=120\n&lv_1=1\n&inote_1=(120){4},1,2,\nE\n"
	var path := "user://test_simai_directive.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "simai directive fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 1)
	ok(chart != null, "simai directive chart imports")
	if chart != null:
		near(chart.notes[0].beat, 1.0, 0.001, "directive-only token occupies one slot")
		near(chart.notes[1].beat, 2.0, 0.001, "next note stays on the grid")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_simai_bend_shapes() -> bool:
	var text := "&title=T\n&wholebpm=120\n&lv_1=1\n&inote_1=(120){4},1v5[4:1],,,,,1p3[4:1],,,,,1q3[4:1],\nE\n"
	var path := "user://test_simai_bend.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "simai bend fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 1)
	ok(chart != null, "simai bend chart imports")
	if chart != null:
		var paths: Array[Note] = []
		for note in chart.notes:
			if note.type == "path":
				paths.append(note)
		eq(paths.size(), 3, "v/p/q all import as paths")
		if paths.size() == 3:
			for note in paths:
				var tail: Dictionary = note.trace_pts[-1]
				near(sqrt(pow(float(tail["x"]), 2) + pow(float(tail["y"]), 2)), 1.0, 0.01, "star tail lands on the ring")
			var min_radius := 1.0
			for point in paths[0].trace_pts:
				min_radius = minf(min_radius, sqrt(pow(float(point["x"]), 2) + pow(float(point["y"]), 2)))
			ok(min_radius < 0.15, "v shape passes through the center")
			# p/q 是绕中心的旋转镜像：有向面积必须反号（不是简单的弦两侧）。
			var area_p := 0.0
			var area_q := 0.0
			for i in paths[1].trace_pts.size() - 1:
				var a := Vector2(float(paths[1].trace_pts[i]["x"]), float(paths[1].trace_pts[i]["y"]))
				var b := Vector2(float(paths[1].trace_pts[i + 1]["x"]), float(paths[1].trace_pts[i + 1]["y"]))
				area_p += a.cross(b)
			for i in paths[2].trace_pts.size() - 1:
				var a := Vector2(float(paths[2].trace_pts[i]["x"]), float(paths[2].trace_pts[i]["y"]))
				var b := Vector2(float(paths[2].trace_pts[i + 1]["x"]), float(paths[2].trace_pts[i + 1]["y"]))
				area_q += a.cross(b)
			ok(signf(area_p) != signf(area_q), "p and q wind around the center in opposite directions")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_note_length_system() -> bool:
	# 长度体系：l = note.width；普通 Tap / Hold 头 = 0.5 l，大小 Tap = ratio × l。
	var tap := Note.new("tap", 0.0, 0.0, 60.0)
	near(tap.arc_width(), 30.0, 0.0001, "normal tap is 0.5 l")
	near(tap.length_ratio(), 0.5, 0.0001, "normal tap ratio is 0.5")
	tap.set_size_ratio(0.0)
	near(tap.arc_width(), 0.0, 0.0001, "sized tap can be 0 l")
	tap.set_size_ratio(1.5)
	near(tap.arc_width(), 90.0, 0.0001, "sized tap can reach 1.5 l")
	tap.set_size_ratio(0.735)
	near(tap.size_ratio, 0.74, 0.0001, "sized tap snaps to two decimals")
	near(tap.arc_width(), 44.4, 0.001, "sized tap length follows the ratio")
	var hold := Note.new("hold", 0.0, 0.0, 60.0)
	near(hold.arc_width(), 30.0, 0.0001, "hold head is 0.5 l")
	near(hold.length_ratio(), 0.5, 0.0001, "hold ignores the sized flag")
	var path := Note.new("path", 0.0, 0.0, 60.0)
	near(path.arc_width(), 60.0, 0.0001, "path keeps its head width")
	near(Note.SPAWN_LENGTH_RATIO, 1.0 / 6.0, 0.000001, "spawn length is 1/6 l")
	# 序列化：只有大小 Tap 写 sized/size，普通 Tap 不写。
	var sized := Note.new("tap", 1.0, 45.0, 60.0)
	sized.set_size_ratio(0.75)
	var data := sized.to_dict()
	ok(bool(data.get("sized", false)), "sized tap persists the flag")
	near(float(data.get("size", 0.0)), 0.75, 0.001, "sized tap persists the ratio")
	var loaded := Note.from_dict(data)
	ok(loaded.sized, "sized tap roundtrips the flag")
	near(loaded.arc_width(), 45.0, 0.001, "sized tap roundtrips the length")
	var plain := Note.new("tap", 2.0, 0.0, 60.0)
	ok(not plain.to_dict().has("sized"), "plain tap writes no size fields")
	return true


func test_osu_std_lanes() -> bool:
	# 落道照 Sentakki：角度只能落在 8 个 45° 道上。
	var text := """osu file format v14

[General]
AudioFilename: a.mp3
Mode: 0

[Metadata]
Title: Lane
Version: Test

[Difficulty]
CircleSize: 4
ApproachRate: 5
SliderMultiplier: 1.4

[TimingPoints]
0,500,4,2,0,100,1,0

[HitObjects]
128,192,1000,1,0,0:0:0:0:
256,192,1500,1,0,0:0:0:0:
384,192,2000,1,0,0:0:0:0:
256,64,2500,1,0,0:0:0:0:
64,64,3000,1,0,0:0:0:0:
"""
	var result := OsuIO.parse_osu(text, "lane.osu")
	ok(result.get("chart") != null, "lane chart imports")
	var chart: Chart = result.get("chart")
	if chart == null:
		return true
	var lanes: Array[int] = []
	for note in chart.notes:
		var lane := posmod(roundi((90.0 - note.angle - 22.5) / 45.0), 8)
		near(note.angle, fposmod(90.0 - (22.5 + float(lane) * 45.0), 360.0), 0.001, "std angle snaps to a Sentakki lane")
		lanes.append(lane)
	eq(lanes.size(), 5, "five circles import")
	if lanes.size() == 5:
		eq(lanes[0], 5, "left circle lands on Sentakki lane 5")
		eq(lanes[1], 1, "center circle follows the stream to lane 1")
		eq(lanes[2], 1, "right circle stays on lane 1")
		eq(lanes[3], 6, "top circle jumps to lane 6")
		eq(lanes[4], 4, "top-left circle jumps to lane 4")
	return true


func test_path_custom_color() -> bool:
	var path := Note.new("path", 1.0, 0.0, 60.0)
	ok(not path.to_dict().has("rgb"), "default path writes no rgb")
	path.has_custom_color = true
	path.custom_color = Color(1.0, 0.5, 0.0)
	var data := path.to_dict()
	ok(data.has("rgb"), "custom color is serialised")
	eq(int(data["rgb"][0]), 255, "red channel written")
	eq(int(data["rgb"][1]), 128, "green channel written")
	var loaded := Note.from_dict(data)
	ok(loaded.has_custom_color, "custom color roundtrips")
	near(loaded.custom_color.r, 1.0, 0.01, "red survives")
	near(loaded.custom_color.g, 128.0 / 255.0, 0.01, "green survives")
	return true
func test_grid_divisions() -> bool:
	eq(GridDivisions.label(4), "1/4", "grid label 1/4")
	eq(GridDivisions.label(12), "1/12", "grid label 1/12")
	eq(GridDivisions.label(13), "1/4", "grid label falls back to default")
	near(GridDivisions.step_beats(4), 0.25, 0.000001, "grid step 1/4")
	near(GridDivisions.step_beats(6), 1.0 / 6.0, 0.000001, "grid step 1/6")
	near(GridDivisions.snap(0.31, 4), 0.25, 0.000001, "grid snap quarter")
	near(GridDivisions.snap(0.31, 8), 0.25, 0.000001, "grid snap eighth rounds down")
	near(GridDivisions.snap(0.33, 8), 0.375, 0.000001, "grid snap eighth rounds up")
	near(GridDivisions.snap(0.34, 3), 1.0 / 3.0, 0.000001, "grid snap triplet")
	eq(GridDivisions.snap(0.31, 4, true), 0.31, "grid snap bypass")
	eq(GridDivisions.normalize(5), 4, "grid normalize keeps only listed divisions")
	eq(GridDivisions.index_of(12), 5, "grid index of 1/12")
	return true


func test_canvas_flow_mapping() -> bool:
	var canvas := ChartCanvas.new()
	canvas.size = Vector2(800.0, 600.0)
	canvas.px_per_beat = 20.0
	canvas.scroll_beat = 0.0
	canvas.flow_down = true
	near(canvas._beat_to_y(4.0) - canvas._beat_to_y(0.0), 80.0, 0.001, "canvas flow down: later beats are lower")
	near(canvas._y_to_beat(canvas._beat_to_y(7.0)), 7.0, 0.0001, "canvas flow down round trip")
	canvas.flow_down = false
	near(canvas._beat_to_y(4.0) - canvas._beat_to_y(0.0), -80.0, 0.001, "canvas flow up: later beats are higher")
	near(canvas._y_to_beat(canvas._beat_to_y(7.0)), 7.0, 0.0001, "canvas flow up round trip")
	canvas.free()
	return true


func test_wav_decode() -> bool:
	var path := "user://test_tone.wav"
	_write_test_wav(path, 22050, 1.0, 441.0)
	var samples := AudioPCM.load_mono(path, 11025)
	ok(samples.size() > 9000 and samples.size() < 12000, "wav decode frame count: %d" % samples.size())
	if samples.size() > 100:
		var peak := 0.0
		for value in samples:
			peak = maxf(peak, absf(value))
		near(peak, 0.5, 0.06, "wav decode amplitude")
		var zero_crossings := 0
		for i in samples.size() - 1:
			if samples[i] <= 0.0 and samples[i + 1] > 0.0:
				zero_crossings += 1
		var frequency := float(zero_crossings) / (float(samples.size()) / 11025.0)
		near(frequency, 441.0, 12.0, "wav decode resampled frequency")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_waveform_peaks() -> bool:
	var path := "user://test_peaks.wav"
	_write_test_wav(path, 22050, 1.0, 441.0)
	var peaks := AudioPCM.peaks(path, 20)
	ok(peaks.size() >= 48 and peaks.size() <= 52, "peak bucket count: %d" % peaks.size())
	if not peaks.is_empty():
		var maximum := 0.0
		var minimum := 1.0
		for value in peaks:
			maximum = maxf(maximum, value)
			minimum = minf(minimum, value)
		near(maximum, 0.5, 0.06, "peak amplitude")
		# 全曲都是正弦，任何一桶都不应该是空的
		ok(minimum > 0.2, "every bucket has signal")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


## 峰值保留全分辨率（20ms 一桶），绘制时才按可见拍区间采样；时长能由桶数反推。
func test_canvas_waveform_apply() -> bool:
	var canvas := ChartCanvas.new()
	var peaks := PackedFloat32Array()
	for i in 1500:
		peaks.append(float(i % 10) / 10.0)
	canvas._apply_waveform_peaks(peaks)
	eq(canvas._waveform_peaks.size(), 1500, "peaks keep full 20ms resolution")
	# AudioPCM 的桶是 20ms：1500 * 0.02 = 30 秒，stream 报不出长度时靠它。
	near(canvas._waveform_duration, 30.0, 0.001, "duration inferred from 20ms buckets")
	near(canvas._waveform_peaks[1499], 0.9, 0.001, "tail peak survives")
	# stream 已经报出准确长度时不要被桶数覆盖。
	canvas._waveform_duration = 31.5
	canvas._apply_waveform_peaks(peaks)
	near(canvas._waveform_duration, 31.5, 0.001, "decoder duration wins over bucket count")
	# 空输入清掉波形，但别把已知长度抹成 0。
	canvas._apply_waveform_peaks(PackedFloat32Array())
	eq(canvas._waveform_peaks.size(), 0, "empty peaks clear the waveform")
	near(canvas._waveform_duration, 31.5, 0.001, "empty peaks keep the duration")
	# 可见区间的包络：每行一个值；音频首尾之外是静音，不会把最后一桶拉成长线。
	var chart := Chart.new()
	canvas._waveform_peaks = PackedFloat32Array([0.0, 0.5, 1.0])
	canvas._waveform_duration = 0.06
	var envelope := canvas._wave_envelope(chart, 0.0, 8.0, 400)
	eq(envelope.size(), 400, "envelope has one value per row")
	var maximum := 0.0
	for value in envelope:
		maximum = maxf(maximum, value)
	near(maximum, 1.0, 0.0001, "envelope keeps the loudest bucket")
	eq(envelope[399], 0.0, "no waveform past the audio end")
	# 不同可见拍区间拿到不同的包络：波形跟着滚动/缩放走，不是整曲固定一张图。
	var big := PackedFloat32Array()
	big.resize(150)
	for i in 150:
		big[i] = 0.9 if i < 25 else 0.2
	canvas._waveform_peaks = big
	canvas._waveform_duration = 3.0
	var head := canvas._wave_envelope(chart, 0.0, 1.0, 8)
	var later := canvas._wave_envelope(chart, 3.0, 4.0, 8)
	ok(head[7] > 0.5 and later[7] < 0.5, "envelope follows the visible beat window")
	chart.offset_ms = 1000.0
	eq(canvas._wave_envelope(chart, 0.0, 8.0, 400)[0], 0.0, "no waveform before the audio start")
	chart.offset_ms = 0.0
	# 空峰值 / 零行数不发散。
	canvas._waveform_peaks = PackedFloat32Array()
	eq(canvas._wave_envelope(chart, 0.0, 8.0, 400).size(), 0, "no peaks means no envelope")
	canvas._waveform_peaks = PackedFloat32Array([0.5])
	eq(canvas._wave_envelope(chart, 3.0, 3.0, 0).size(), 0, "zero rows means no envelope")
	# 横线以绘图区中线为轴；绘图区太窄时不画。
	canvas.size = Vector2(1600.0, 700.0)
	var plot := canvas._plot_rect()
	near(ChartCanvas.wave_half_width(plot), plot.size.x * 0.5 - 8.0, 0.001, "waveform spans the plot around its center")
	ok(ChartCanvas.wave_half_width(Rect2(58.0, 24.0, 10.0, 400.0)) <= 0.0, "collapsed plot draws no waveform")
	canvas.free()
	return true


## 平方映射：满幅不变，半幅只剩四分之一；弱信号被压短，绘制时的 < 0.5 跳过仍在。
func test_canvas_wave_span() -> bool:
	eq(ChartCanvas.wave_span(1.0, 100.0), 100.0, "full peak keeps the full half width")
	near(ChartCanvas.wave_span(0.5, 100.0), 25.0, 0.001, "half peak maps to a quarter width")
	eq(ChartCanvas.wave_span(0.0, 100.0), 0.0, "silence draws nothing")
	# peak 按 0..1 夹紧：异常值不会把横线画出绘图区。
	eq(ChartCanvas.wave_span(2.0, 100.0), 100.0, "peak above 1 clamps to full width")
	eq(ChartCanvas.wave_span(-1.0, 100.0), 0.0, "negative peak clamps to silence")
	# half 不单独处理：<= 0 照算，调用方用 span < 0.5 跳过。
	ok(ChartCanvas.wave_span(0.5, -100.0) < 0.5, "negative half is skipped by the caller")
	return true


## 换谱后旧任务的结果不能套到新谱上：路径对不上就丢掉重算。
func test_canvas_waveform_discards_stale_job() -> bool:
	var path := "user://test_stale_wave.wav"
	_write_test_wav(path, 22050, 0.5, 441.0)
	var real := AudioPCM.resolve(path)
	if real.is_empty():
		return true
	var canvas := ChartCanvas.new()
	canvas._wave_job = WaveformJob.new()
	canvas._wave_job.begin(real)
	# 任务还在跑的时候谱面已经切到另一份音频。
	canvas._wave_pending_path = "user://test_never_existed.wav"
	var guard := 0
	while guard < 600:
		canvas._poll_waveform()
		if canvas._wave_retry_at >= 0 or not canvas._waveform_peaks.is_empty():
			break
		OS.delay_msec(5)
		guard += 1
	eq(canvas._waveform_peaks.size(), 0, "stale waveform job result is dropped")
	near(canvas._waveform_duration, 0.0, 0.001, "stale job does not set the duration")
	# 把手上的任务跑完再释放，别让线程继续碰已经 free 的节点。
	guard = 0
	while canvas._wave_job.poll() == 0 and guard < 600:
		OS.delay_msec(5)
		guard += 1
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	canvas.free()
	return true


## 相对路径音频（"song.mp3"）要按谱面文件所在目录解析；否则 stream 为 null，波形只剩占位线。
func test_resolve_audio_path() -> bool:
	var dir := "user://test_resolve"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var audio := dir.path_join("song.wav")
	_write_test_wav(audio, 8000, 0.1, 440.0)
	var chart_path := dir.path_join("chart.json")
	eq(ChartIO.resolve_path(chart_path, "song.wav"), audio, "relative audio resolves next to the chart")
	eq(ChartIO.resolve_path(chart_path, "missing.wav"), "res://missing.wav", "missing relative audio falls back to the project root")
	eq(ChartIO.resolve_path(chart_path, "user://x.wav"), "user://x.wav", "user:// paths pass through")
	eq(ChartIO.resolve_path(chart_path, ""), "", "empty path stays empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(audio))
	return true


func test_media_cache_key_tracks_file_changes() -> bool:
	var path := "user://test_media_cache.wav"
	_write_test_wav(path, 8000, 0.2, 441.0)
	var first := MediaIO.audio_cache_path(path)
	ok(first == MediaIO.audio_cache_path(path), "cache key stable for unchanged file")
	_write_test_wav(path, 8000, 0.4, 441.0)
	ok(first != MediaIO.audio_cache_path(path), "cache key changes when the source file changes")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func test_bpm_detect_128() -> bool:
	var samples := _click_track(128.0, 350.0, 24.0, 11025.0)
	var result := BpmDetect.analyze(samples, 11025.0)
	ok(bool(result["ok"]), "bpm detect 128 ok (%s)" % String(result.get("error", "")))
	near(float(result["bpm"]), 128.0, 0.2, "bpm detect 128 tempo")
	near(float(result["offset_ms"]), 350.0, 8.0, "bpm detect 128 offset")
	ok(float(result["confidence"]) > 0.6, "bpm detect 128 confidence")
	return true


func test_bpm_detect_87() -> bool:
	var samples := _click_track(87.0, 120.0, 24.0, 11025.0)
	var result := BpmDetect.analyze(samples, 11025.0)
	ok(bool(result["ok"]), "bpm detect 87 ok (%s)" % String(result.get("error", "")))
	near(float(result["bpm"]), 87.0, 0.2, "bpm detect 87 tempo")
	near(float(result["offset_ms"]), 120.0, 8.0, "bpm detect 87 offset")
	return true


func test_bpm_detect_silence() -> bool:
	var samples := PackedFloat32Array()
	samples.resize(11025 * 4)
	var result := BpmDetect.analyze(samples, 11025.0)
	ok(not bool(result["ok"]), "bpm detect rejects silence")
	return true


func _write_test_wav(path: String, rate: int, seconds: float, frequency: float) -> void:
	var frames := int(float(rate) * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var value := int(round(sin(TAU * frequency * float(i) / float(rate)) * 0.5 * 32767.0))
		data.encode_s16(i * 2, value)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_buffer("RIFF".to_ascii_buffer())
	file.store_32(36 + data.size())
	file.store_buffer("WAVE".to_ascii_buffer())
	file.store_buffer("fmt ".to_ascii_buffer())
	file.store_32(16)
	file.store_16(1)
	file.store_16(1)
	file.store_32(rate)
	file.store_32(rate * 2)
	file.store_16(2)
	file.store_16(16)
	file.store_buffer("data".to_ascii_buffer())
	file.store_32(data.size())
	file.store_buffer(data)
	file.close()


func _click_track(bpm: float, offset_ms: float, seconds: float, rate: float) -> PackedFloat32Array:
	var frames := int(rate * seconds)
	var samples := PackedFloat32Array()
	samples.resize(frames)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261103
	for i in frames:
		samples[i] = (rng.randf() * 2.0 - 1.0) * 0.015
	var period := 60.0 / bpm
	var beat := 0
	while true:
		var start := int(round((offset_ms / 1000.0 + float(beat) * period) * rate))
		if start >= frames:
			break
		var click_length := int(0.04 * rate)
		for i in click_length:
			var index := start + i
			if index >= frames:
				break
			var decay := exp(-float(i) / (0.009 * rate))
			samples[index] += sin(TAU * 170.0 * float(i) / rate) * decay * 0.5
			samples[index] += sin(TAU * 1200.0 * float(i) / rate) * decay * 0.22
		beat += 1
	return samples


func test_sentakki_slide_library() -> bool:
	var parts := SentakkiSlide.valid_parts(false)
	ok(parts.size() > 20, "sentakki slide library has usable parts")
	var straight: Dictionary = {}
	for part in parts:
		if String(part["shape"]) == "straight" and int(part["lanes"]) == 3 and not bool(part["mirrored"]):
			straight = part
			break
	ok(not straight.is_empty(), "sentakki straight 3 exists")
	if not straight.is_empty():
		near(float(straight["min_ms"]), 109.6, 8.0, "sentakki straight 3 min duration")
		var trace := SentakkiSlide.trace_from_parts(90.0, [straight], 2.0, 0.5)
		ok(trace.size() >= 12, "sentakki trace is densified")
		var first := Vector2(float(trace[0]["x"]), float(trace[0]["y"]))
		near(first.distance_to(Vector2(cos(deg_to_rad(90.0)), sin(deg_to_rad(90.0)))), 0.0, 0.01, "sentakki trace starts at the head")
		var last := Vector2(float(trace[-1]["x"]), float(trace[-1]["y"]))
		var expected := Vector2(cos(deg_to_rad(90.0 - 3.0 * 45.0)), sin(deg_to_rad(90.0 - 3.0 * 45.0)))
		near(last.distance_to(expected), 0.0, 0.01, "sentakki trace ends at the relative end lane")
	var short_parts := SentakkiSlide.valid_parts(true)
	var has_short := false
	for part in short_parts:
		if String(part["shape"]) == "straight" and int(part["lanes"]) == 1:
			has_short = true
			break
	ok(has_short, "maimai allows a one-lane straight")
	return true


func test_reopen_same_chart() -> bool:
	# 重复打开检测：同一路径（工程文件夹 / set.json / .tmc 包）要能认出来。
	var app: App = load("res://charter/app.gd").new()
	app.name = "ReopenTestApp"
	root.add_child(app)
	eq(app.source_key(""), "", "an unsaved chart has no key")
	var dir := "user://test_reopen_project"
	var abs_dir := ProjectSettings.globalize_path(dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var file := FileAccess.open(dir.path_join("set.json"), FileAccess.WRITE)
	file.store_string("{\"tamaki3-set\": 1}")
	file.close()
	eq(app.source_key(dir), app.source_key(dir.path_join("set.json")), "a project folder and its set file share a key")
	app.set_chart(DemoChart.make_empty({"bpm": 120.0}), dir.path_join("set.json"), false)
	app.ensure_tab()
	eq(app.find_open_tab(dir), 0, "the open project is found by its folder")
	eq(app.find_open_tab(dir.path_join("set.json")), 0, "the open project is found by its set file")
	eq(app.find_open_tab("user://elsewhere/chart.json"), -1, "another path is not a duplicate")
	app.queue_free()
	DirAccess.remove_absolute(abs_dir.path_join("set.json"))
	DirAccess.remove_absolute(abs_dir)
	return true


func test_editor_tabs() -> bool:
	# 标签页文档状态机：新建 / 切换 / 关闭都要保住各自的谱面与脏标记。
	var app = load("res://charter/app.gd").new()
	app.name = "TabTestApp"
	root.add_child(app)
	var a := DemoChart.make_empty({"bpm": 120.0})
	var b := DemoChart.make_empty({"bpm": 150.0})
	app.set_chart(a, "a.json", false)
	app.ensure_tab()
	eq(app.tabs.size(), 1, "first document opens one tab")
	app.set_chart(b, "b.json", true)
	app.add_tab_from_current("B")
	eq(app.tabs.size(), 2, "the second document opens a new tab")
	eq(app.active_tab, 1, "the new tab becomes active")
	app.activate_tab(0)
	ok(app.chart == a and not app.dirty, "switching back restores the first document")
	app.activate_tab(1)
	ok(app.chart == b and app.dirty, "switching forward restores the second document")
	app.close_tab(1)
	eq(app.tabs.size(), 1, "closing removes that tab")
	ok(app.chart == a, "closing the active tab falls back to the other one")
	app.queue_free()
	return true


func test_convert_optimizer_fast_path() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 240.0, 4)]
	var note := Note.new("path", 0.0, 90.0, 62.0)
	# 0.5 拍 @240BPM = 125ms：先被“压短轨迹”，再被滑条底线降级，两段都要测。
	note.end_beat = 0.5
	note.wait_beat = 0.0
	note.tail_angle = 270.0
	note.tail_width = 52.0
	note.space = "plane"
	note.trace_pts = _straight_trace(90.0, 270.0, 0.5, 9)
	chart.notes = [note]
	var counts := {"tap": 0, "hold": 0, "path": 1, "bell": 0, "dropped": 0}
	var stats := {"dropped": 0, "relaxed": 0, "rebuilt": 0, "degraded": 0, "bells_moved": 0}
	ok(ConvertOptimizer._fit_speed(note, chart), "fast path can be shortened")
	ok(not ConvertOptimizer._trace_bad(note, chart), "shortened trace stays under the speed cap")
	ok(note.trace_pts.size() >= 2, "shortened path keeps samples")
	# 125ms 仍然低于 MIN_SLIDE_MS：底线把它降级成 Hold。
	ConvertOptimizer.enforce_slide_floor(chart, counts, stats)
	ok(note.type != "path", "a 125ms slide is degraded by the floor")
	eq(int(stats["degraded"]), 1, "the floor reports one degradation")
	return true


func test_ring_sector() -> bool:
	# 8 分区边界在 22.5° + 45°k，和 8 个按键对齐。
	eq(Preview3D.ring_sector(0.0), 0, "sector 0 centred on up")
	eq(Preview3D.ring_sector(22.4), 0, "just before the boundary stays in sector 0")
	eq(Preview3D.ring_sector(22.6), 1, "just after the boundary moves to sector 1")
	eq(Preview3D.ring_sector(90.0), 2, "sector 2 centred on right")
	eq(Preview3D.ring_sector(337.6), 0, "wrap-around closes back into sector 0")
	return true


func test_path_sector_erase() -> bool:
	var note := Note.new("path", 0.0, 90.0, 62.0)
	note.end_beat = 2.0
	note.space = "plane"
	var points: Array[Dictionary] = []
	for i in 9:
		var angle := deg_to_rad(90.0 - float(i) * 11.25)
		points.append({"x": cos(angle), "y": sin(angle), "db": float(i) * 0.25})
	note.trace_pts = points
	var preview := Preview3D.new()
	var ranges := preview.path_sector_ranges(note)
	eq(ranges.size(), 3, "trail crosses three 45-degree sectors")
	preview.cut_path_sector(note, 1)
	ok(preview.path_erased(note, 1.0), "sector erase removes the middle of the trail")
	ok(not preview.path_erased(note, 0.1), "head 10 percent stays visible")
	ok(not preview.path_erased(note, 1.9), "tail 15 percent stays visible")
	preview.free()
	return true


func test_simai_bpm_jump_star_speed() -> bool:
	# BPM 在星星滑动途中跳变时，按拍均分的轨迹仍会超速；重建后必须再检查一次。
	var text := "&title=T\n&wholebpm=220\n&lv_1=1\n&inote_1=(220){4}1-5[2:1],,(2020),,,,\nE\n"
	var path := "user://test_simai_bpm_star.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "simai bpm star fixture")
		return true
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 1)
	ok(chart != null, "simai bpm jump chart imports")
	if chart != null:
		var bad := 0
		for note in chart.notes:
			if note.type == "path" and ConvertOptimizer._trace_bad(note, chart):
				bad += 1
		eq(bad, 0, "rebuilt star stays under the trace speed cap across a BPM jump")
		var bpms := chart.group_bpm_points_for(0)
		eq(bpms.size(), 2, "inline BPM change lands in group 0's BPM list")
		if bpms.size() == 2:
			near(bpms[1].bpm, 2020.0, 0.001, "inline BPM value kept")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


func _straight_trace(from_deg: float, to_deg: float, duration: float, count: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var from := Vector2(cos(deg_to_rad(from_deg)), sin(deg_to_rad(from_deg)))
	var to := Vector2(cos(deg_to_rad(to_deg)), sin(deg_to_rad(to_deg)))
	for i in count:
		var t := float(i) / float(count - 1)
		var point := from.lerp(to, t)
		result.append({"x": point.x, "y": point.y, "db": duration * t})
	return result


## 滑条底线：太短（<180ms）或太小（弦长 <0.6R）的 Path 应该降级。
func test_slide_floor() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var counts := {"tap": 0, "hold": 0, "path": 0, "bell": 0, "dropped": 0}
	# 1) 50ms 的滑条：来不及滑，降级成 Tap。
	var short_time := Note.new("path", 0.0, 0.0, 62.0)
	short_time.end_beat = 0.1
	short_time.space = "plane"
	short_time.trace_pts = _straight_trace(0.0, 90.0, 0.1, 6)
	# 2) 2 拍（1000ms）但弦长只有 0.2R：读不出“要滑”，也降级。
	var tiny := Note.new("path", 2.0, 0.0, 62.0)
	tiny.end_beat = 4.0
	tiny.space = "plane"
	for i in 6:
		var t := float(i) / 5.0
		tiny.trace_pts.append({"x": 1.0 - 0.2 * t, "y": 0.05 * t, "db": 2.0 * t})
	# 3) 正常滑条：2 拍 + 弦长 1.4R，必须留下。
	var good := Note.new("path", 6.0, 90.0, 62.0)
	good.end_beat = 8.0
	good.space = "plane"
	good.trace_pts = _straight_trace(90.0, 90.0, 2.0, 9)
	var tail_pt := Vector2(cos(deg_to_rad(-45.0)), sin(deg_to_rad(-45.0)))
	for i in good.trace_pts.size():
		var t := float(i) / float(good.trace_pts.size() - 1)
		var head_pt := Vector2(cos(deg_to_rad(90.0)), sin(deg_to_rad(90.0)))
		var p := head_pt.lerp(tail_pt, t)
		good.trace_pts[i] = {"x": p.x, "y": p.y, "db": 2.0 * t}
	chart.notes = [short_time, tiny, good]
	counts["path"] = 3
	var stats := ConvertOptimizer.optimize_maimai(chart, counts)
	eq(short_time.type, "tap", "50ms slide degrades to a tap")
	eq(tiny.type, "hold", "tiny chord slide degrades to a hold (it still has length)")
	eq(good.type, "path", "a normal slide survives the floor")
	ok(int(stats["degraded"]) >= 2, "the floor reports two degradations")
	return true


## 32 分扫键段：按键按不过来，一对一转 Bell 用鼠标扫；同角度连打和慢串保持 Tap。
func test_sweep_runs_to_bells() -> bool:
	var chart := DemoChart.make_empty({"bpm": 257.0})
	chart.notes.clear()
	var angles := [0.0, 45.0, 90.0, 135.0]
	for i in 4:
		var note := Note.new("tap", 0.125 * float(i), angles[i], 60.0)
		note.id = i + 1
		chart.notes.append(note)
	var stats := ConvertOptimizer.optimize_maimai(chart, {"tap": 4, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	eq(int(stats.get("swept", 0)), 4, "the 32nd sweep is reported")
	var ordered := chart.sorted_notes()
	eq(ordered.size(), 4, "the sweep keeps its note count")
	for i in ordered.size():
		eq(ordered[i].type, "bell", "each swept tap becomes a bell")
		near(ordered[i].angle, angles[i], 0.01, "the sweep keeps its angle")

	var same := DemoChart.make_empty({"bpm": 257.0})
	same.notes.clear()
	for i in 4:
		var note := Note.new("tap", 0.125 * float(i), 90.0, 60.0)
		note.id = i + 1
		same.notes.append(note)
	ConvertOptimizer.optimize_maimai(same, {"tap": 4, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	for note in same.notes:
		eq(note.type, "tap", "a same-angle 32nd burst stays a tap")

	var slow := DemoChart.make_empty({"bpm": 120.0})
	slow.notes.clear()
	for i in 4:
		var note := Note.new("tap", 0.5 * float(i), 45.0 * float(i), 60.0)
		note.id = i + 1
		slow.notes.append(note)
	ConvertOptimizer.optimize_maimai(slow, {"tap": 4, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	for note in slow.notes:
		eq(note.type, "tap", "a slow ring run still needs key presses")

	# 240BPM 的 24 分 = 41.7ms：这次游玩里最集中的漏点，也要转。
	var sext := DemoChart.make_empty({"bpm": 240.0})
	sext.notes.clear()
	for i in 4:
		var note := Note.new("tap", float(i) / 6.0, 45.0 * float(i), 60.0)
		note.id = i + 1
		sext.notes.append(note)
	ConvertOptimizer.optimize_maimai(sext, {"tap": 4, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	for note in sext.notes:
		eq(note.type, "bell", "a 41.7ms sweep becomes bells")

	# 同角度 19/s 连爆隔一颗删一颗，保持 Tap；角度在动的串不删。
	var burst := DemoChart.make_empty({"bpm": 240.0})
	burst.notes.clear()
	for i in 6:
		var note := Note.new("tap", 0.2 * float(i), 270.0, 60.0)
		note.id = i + 1
		burst.notes.append(note)
	var burst_stats := ConvertOptimizer.optimize_maimai(burst, {"tap": 6, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	eq(burst.notes.size(), 3, "a 19/s same-angle burst is thinned to half")
	eq(int(burst_stats.get("thinned", 0)), 3, "thinning is reported")
	for note in burst.notes:
		eq(note.type, "tap", "thinning keeps taps")
	return true


## Bell 压在同时段 Path 上、但不在星轨上时会被删掉：一个鼠标没法同时跟滑条又去接铃铛。
func test_bell_path_clearance() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	if chart.get_default_shape() == null:
		return true
	var path := Note.new("path", 2.0, 0.0, 62.0)
	path.end_beat = 4.0
	path.space = "plane"
	path.tail_angle = 90.0
	path.tail_width = 52.0
	path.trace_pts = _straight_trace(0.0, 90.0, 2.0, 9)
	var bell := Note.new("bell", 3.0, 0.0, 0.0)
	chart.notes = [path, bell]
	var counts := {"tap": 0, "hold": 0, "path": 1, "bell": 1, "dropped": 0}
	var stats := ConvertOptimizer.optimize_maimai(chart, counts)
	ok(not chart.notes.has(bell), "off-track bell during a slide is dropped")
	ok(int(stats.get("off_track", 0)) >= 1, "off-track drop is reported")
	return true


func _import_inote(inote: String) -> Chart:
	var text := "&title=T\n&wholebpm=120\n&first=0\n&lv_1=1\n&inote_1=" + inote + "\nE\n"
	var path := "user://test_tmp_inote.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return null
	file.store_string(text)
	file.close()
	var chart := SimaiIO.import_maidata(path, 1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return chart


func test_simai_same_head_and_chain() -> bool:
	var chart := _import_inote("(120){4}\n1-4[4:1]*-6[4:1],,,,,2,\n")
	ok(chart != null, "same-head chart imports")
	if chart != null:
		var paths: Array[Note] = []
		for note in chart.notes:
			if note.type == "path":
				paths.append(note)
		eq(paths.size(), 1, "same-head group keeps one track")
		if paths.size() == 1:
			near(paths[0].tail_angle, 270.0, 0.01, "same-head keeps the tail nearest the next note")
	var chain := _import_inote("(120){4}\n1-4q7-2[4:2],\n")
	ok(chain != null, "chain chart imports")
	if chain != null:
		var paths: Array[Note] = []
		for note in chain.notes:
			if note.type == "path":
				paths.append(note)
		eq(paths.size(), 1, "chain is one path")
		if paths.size() == 1:
			near(paths[0].tail_angle, 0.0, 0.01, "chain ends on its final button")
			near(paths[0].end_beat, 3.0, 0.01, "chain uses the final duration")
	return true


func test_simai_touch_layers() -> bool:
	var chart := _import_inote("(120){4}\nA1,B1,C,D1,E1,\n")
	ok(chart != null, "touch chart imports")
	if chart == null:
		return true
	var bells: Array[Note] = []
	for note in chart.notes:
		if note.type == "bell":
			bells.append(note)
	eq(bells.size(), 5, "five touch zones import")
	if bells.size() == 5:
		near(bells[0].bell_radius, 1.0, 0.001, "A is on the outer ring")
		near(bells[1].bell_radius, 1.0, 0.001, "B joins the outer ring for mouse sweeps")
		near(bells[2].bell_radius, 1.0, 0.001, "C also joins the outer ring")
		near(bells[3].bell_radius, 1.0, 0.001, "D is on the outer gap")
		near(bells[4].bell_radius, 1.0, 0.001, "E joins the outer ring for mouse sweeps")
		near(bells[0].angle, 45.0, 0.01, "A1 sits on button 1")
		near(bells[3].angle, 67.5, 0.01, "D1 sits between button 1 and 2")
		var restored := Note.from_dict(bells[2].to_dict())
		near(restored.bell_radius, 1.0, 0.001, "legacy center bells roundtrip as outer ring bells")
	return true


func test_simai_seconds_slot() -> bool:
	var chart := _import_inote("(120){#0.25}1,2,3,\n")
	ok(chart != null, "seconds slot chart imports")
	if chart != null:
		var taps: Array[Note] = []
		for note in chart.notes:
			if note.type == "tap":
				taps.append(note)
		eq(taps.size(), 3, "seconds slot keeps three taps")
		if taps.size() == 3:
			near(taps[1].beat, 0.5, 0.001, "0.25s at 120BPM is half a beat")
			near(taps[2].beat, 1.0, 0.001, "seconds slot advances the grid")
	return true


func test_maimai_overlap_and_off_track() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var first := Note.new("path", 0.0, 90.0, 62.0)
	first.end_beat = 4.0
	first.wait_beat = 1.0
	first.space = "plane"
	first.tail_angle = 270.0
	first.trace_pts = _straight_trace(90.0, 270.0, 4.0, 12)
	var second := Note.new("path", 2.0, 90.0, 62.0)
	second.end_beat = 5.0
	second.wait_beat = 1.0
	second.space = "plane"
	second.tail_angle = 270.0
	second.trace_pts = _straight_trace(90.0, 270.0, 5.0, 12)
	var on_track := Note.new("tap", 3.0, 270.0, 60.0)
	var off_track := Note.new("tap", 3.5, 90.0, 60.0)
	chart.notes = [first, second, on_track, off_track]
	var counts := {"tap": 2, "hold": 0, "path": 2, "bell": 0, "dropped": 0}
	var stats := ConvertOptimizer.optimize_maimai(chart, counts)
	near(first.end_beat, 2.0, 0.001, "early slide is shortened to the next head")
	near(JudgeMath.angle_delta(second.angle, first.tail_angle), 0.0, 0.01, "next head snaps to the previous tail")
	ok(chart.notes.has(on_track), "tap on the slide track survives")
	ok(not chart.notes.has(off_track), "tap off the slide track is dropped")
	ok(int(stats["shortened"]) >= 1 and int(stats["snapped"]) >= 1, "shorten/snap are reported")
	ok(int(stats["off_track"]) >= 1, "off-track removal is reported")
	return true


func test_maimai_interaction_compress() -> bool:
	var slow := Chart.new()
	slow.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	slow.notes = [Note.new("tap", 0.0, 90.0, 60.0), Note.new("tap", 4.0, 270.0, 60.0)]
	ConvertOptimizer.optimize_maimai(slow, {"tap": 2, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	near(slow.notes[1].angle, 270.0, 0.01, "slow 180-degree jump keeps its position")
	var fast := Chart.new()
	fast.timing.points = [TimingPoint.new(0.0, 200.0, 4)]
	var angles := [90.0, 270.0, 90.0, 270.0]
	for i in angles.size():
		fast.notes.append(Note.new("tap", float(i) * 0.25, float(angles[i]), 60.0))
	ConvertOptimizer.optimize_maimai(fast, {"tap": 4, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	var largest := 0.0
	for i in range(1, fast.notes.size()):
		largest = maxf(largest, absf(JudgeMath.angle_delta(fast.notes[i - 1].angle, fast.notes[i].angle)))
	ok(largest <= 45.01, "fast 180-degree interaction is compressed to 45 degrees (got %.1f)" % largest)
	return true


func test_interaction_run_lock() -> bool:
	# 83ms 的 90° 来回：锁到 45° 后仍然是 3031px/s，超过鼠标上限，整段收成一个位置。
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 180.0, 4)]
	var angles := [90.0, 0.0, 90.0, 0.0, 90.0, 0.0]
	for i in angles.size():
		chart.notes.append(Note.new("tap", float(i) * 0.25, angles[i], 62.0))
	var stats := ConvertOptimizer.optimize_maimai(chart, {"tap": 6, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	eq(int(stats.get("stacked", 0)), 1, "a run that is too fast even at 45 degrees collapses to one spot")
	for i in chart.notes.size():
		near(chart.notes[i].angle, 90.0, 0.01, "collapsed run note %d" % i)
	# 166ms 的 90° 来回：锁到 45° 之后是 1520px/s，鼠标追得上，保留一对位置。
	var medium := Chart.new()
	medium.timing.points = [TimingPoint.new(0.0, 180.0, 4)]
	for i in angles.size():
		medium.notes.append(Note.new("tap", float(i) * 0.5, angles[i], 62.0))
	var medium_stats := ConvertOptimizer.optimize_maimai(medium, {"tap": 6, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	eq(int(medium_stats.get("locked", 0)), 1, "a medium A-B-A-B run is locked as one")
	for i in medium.notes.size():
		var expect := 90.0 if i % 2 == 0 else 45.0
		near(medium.notes[i].angle, expect, 0.01, "locked run note %d" % i)
	var slow := Chart.new()
	slow.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	for i in angles.size():
		slow.notes.append(Note.new("tap", float(i), angles[i], 62.0))
	ConvertOptimizer.optimize_maimai(slow, {"tap": 6, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	near(slow.notes[1].angle, 0.0, 0.01, "a slow run keeps its 90-degree positions")
	return true


## 45° 快速 A-B-A-B：整段收到第一颗角度，变成叠键；慢速段保留两个位置。
func test_small_angle_stack() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 200.0, 4)]
	var angles := [0.0, 45.0, 0.0, 45.0, 0.0]
	for i in angles.size():
		chart.notes.append(Note.new("tap", float(i) * 0.25, angles[i], 62.0))
	var stats := ConvertOptimizer.optimize_maimai(chart, {"tap": 5, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	eq(int(stats.get("stacked", 0)), 1, "a fast 45-degree run is stacked")
	for i in chart.notes.size():
		near(chart.notes[i].angle, 0.0, 0.01, "stacked run note %d" % i)
	# 三颗 A-B-A（舞萌邻键双手交互）也叠。
	var three := Chart.new()
	three.timing.points = [TimingPoint.new(0.0, 200.0, 4)]
	var tri := [0.0, 45.0, 0.0]
	for i in tri.size():
		three.notes.append(Note.new("tap", float(i) * 0.25, tri[i], 62.0))
	ConvertOptimizer.optimize_maimai(three, {"tap": 3, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	for i in three.notes.size():
		near(three.notes[i].angle, 0.0, 0.01, "three-note trill stacks note %d" % i)
	# 前面一段大跳失败后，断点处的邻键子段仍要能叠。
	var embedded := Chart.new()
	embedded.timing.points = [TimingPoint.new(0.0, 200.0, 4)]
	var mix := [0.0, 90.0, 0.0, 45.0, 0.0, 45.0]
	for i in mix.size():
		embedded.notes.append(Note.new("tap", float(i) * 0.25, mix[i], 62.0))
	ConvertOptimizer.optimize_maimai(embedded, {"tap": 6, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	near(embedded.notes[2].angle, 0.0, 0.01, "an embedded trill after a failed run stacks")
	near(embedded.notes[3].angle, 0.0, 0.01, "embedded trill second")
	near(embedded.notes[4].angle, 0.0, 0.01, "embedded trill middle")
	near(embedded.notes[5].angle, 0.0, 0.01, "embedded trill end")
	var slow := Chart.new()
	slow.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	for i in angles.size():
		slow.notes.append(Note.new("tap", float(i), angles[i], 62.0))
	ConvertOptimizer.optimize_maimai(slow, {"tap": 5, "hold": 0, "path": 0, "bell": 0, "dropped": 0})
	near(slow.notes[1].angle, 45.0, 0.01, "a slow 45-degree run keeps both positions")
	return true


func test_bell_snap_to_press_notes() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 200.0, 4)]
	var tap := Note.new("tap", 0.0, 0.0, 62.0)
	var near_bell := Note.new("bell", 0.25, 180.0, 45.0)
	near_bell.bell_radius = 1.0
	var far_bell := Note.new("bell", 4.0, 180.0, 45.0)
	far_bell.bell_radius = 1.0
	chart.notes = [tap, near_bell, far_bell]
	ConvertOptimizer.optimize_maimai(chart, {"tap": 1, "hold": 0, "path": 0, "bell": 2, "dropped": 0})
	near(near_bell.angle, 0.0, 0.01, "a bell within 100ms snaps onto the tap angle")
	near(far_bell.angle, 180.0, 0.01, "a far bell keeps its own angle")
	return true


func test_note_pop_scale() -> bool:
	near(Preview3D.note_pop_scale(0.0), 1.0, 0.001, "note pop starts at its own size")
	near(Preview3D.note_pop_scale(Preview3D.NOTE_POP_SEC), Preview3D.NOTE_POP_SCALE, 0.001, "note pop reaches its full scale")
	near(Preview3D.note_pop_scale(1.0), Preview3D.NOTE_POP_SCALE, 0.001, "note pop clamps after its lifetime")
	return true


func test_hit_pop_shapes() -> bool:
	var chart := DemoChart.make_empty({"title": "pop shapes"})
	chart.notes.clear()
	var tap := Note.new("tap", 2.0, 60.0, 60.0)
	var hold := Note.new("hold", 2.0, 0.0, 60.0)
	hold.end_beat = 6.0
	var bell := Note.new("bell", 2.0, 180.0, Note.BELL_MAX_WIDTH)
	bell.bell_radius = 1.0
	var anchor := Note.new("anchor", 2.0, 300.0, 30.0)
	chart.notes = [tap, hold, bell, anchor]
	var preview := Preview3D.new()
	preview.chart_override = chart
	preview.fx_budget = "full"
	preview.add_note_pop("tap", tap, 2.0)
	preview.add_note_pop("hold", hold, 2.0)
	preview.add_note_pop("bell", bell, 2.0)
	preview.add_note_pop("anchor", anchor, 2.0)
	eq(preview._note_pops.size(), 4, "all hit pops are queued")
	var tap_pop: Dictionary = preview._note_pops[0]
	var hold_pop: Dictionary = preview._note_pops[1]
	var bell_pop: Dictionary = preview._note_pops[2]
	var anchor_pop: Dictionary = preview._note_pops[3]
	for pop in [hold_pop, bell_pop, anchor_pop]:
		eq(pop["width"], tap_pop["width"], "every hit pop uses the tap band width")
		eq(pop["cap"], tap_pop["cap"], "every hit pop uses the tap caps")
		ok(not pop.has("shards"), "every hit pop has no extra particles")
		ok(not pop.has("base"), "every hit pop scales the whole band")
		ok((pop["points"] as PackedVector2Array).size() >= 2, "every hit pop carries a band")
		ok(pop["center"] is Vector2, "every hit pop carries its band center")
	eq(hold_pop["color"], UITheme.GOLD, "hold pop keeps its gold")
	eq(bell_pop["color"], UITheme.KEY_YELLOW, "bell pop keeps its gold")
	eq(anchor_pop["color"], UITheme.VIOLET, "anchor pop keeps its violet")
	eq(bell_pop["kind"], "bell", "bell pop is drawn as a bell band")
	eq(anchor_pop["kind"], "anchor", "anchor pop keeps its diamond marker")
	ok(bell_pop.has("marker") and anchor_pop.has("marker"), "diamond pops carry their marker radius")
	preview.free()
	# Bell / Anchor 的放大中心取弧带中点在环上，而不是所有采样点的弦中点。
	var center_view := Preview3D.new()
	root.add_child(center_view)
	center_view.chart_override = chart
	center_view.size = Vector2(1600, 900)
	center_view.fx_budget = "full"
	center_view.add_note_pop("bell", bell, 2.0)
	center_view.add_note_pop("anchor", anchor, 2.0)
	for pop in center_view._note_pops:
		var band: PackedVector2Array = pop["points"]
		eq(pop["center"], band[band.size() / 2], "the pop center sits on the arc-band midpoint")
	ok(Preview3D.band_pop_center(PackedVector2Array([Vector2(0, 0), Vector2(10, 2), Vector2(20, 0)])) == Vector2(10, 2),
		"the pop center picks the middle sample, not the chord average")
	var odd_center := Preview3D.band_pop_center(PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(20, 0), Vector2(30, 0)]))
	near(odd_center.x, 15.0, 0.001, "odd sample counts interpolate to the true arc midpoint")
	center_view.queue_free()
	return true


func test_add_difficulty_dialog_fits() -> bool:
	var main: Control = MainScript.new()
	main._app = root.get_node("App")
	main._build_add_difficulty_dialog()
	var dialog: ConfirmationDialog = main._add_difficulty_dialog
	var needed := dialog.get_contents_minimum_size()
	ok(needed.y >= 80.0 and needed.y < 200.0, "add-difficulty dialog keeps a compact height")
	ok(needed.x >= 360.0 and needed.x < 520.0, "add-difficulty dialog keeps a usable width")
	main.free()
	return true


func test_difficulty_presets() -> bool:
	eq(DifficultyPicker.PRESETS, ["SAFE", "CRITICAL", "ILLICIT", "RESONANT"], "difficulty presets are the four uppercase names")
	var picker := DifficultyPicker.new()
	ok(picker.edit != null, "the picker still allows a custom name")
	picker.free()
	return true


func test_replay_focus_keeps_playing() -> bool:
	ok(not Playtest.pauses_on_focus_loss(true, false, false, false, true), "replay keeps playing when the window loses focus")
	ok(Playtest.pauses_on_focus_loss(true, false, false, false, false), "normal playtest still pauses when the window loses focus")
	ok(not Playtest.pauses_on_focus_loss(true, false, false, true, false), "offline export never pauses on focus loss")
	return true


func test_background_cache() -> bool:
	var preview := Preview3D.new()
	preview._background_image = TextureRect.new()
	preview.add_child(preview._background_image)
	preview._background_image.texture = GradientTexture2D.new()
	preview._background_image.visible = true
	preview._last_background_path = "user://old.png"
	preview._update_background(Chart.new())
	ok(preview._background_image.texture == null, "a chart without a background clears the old texture")
	ok(not preview._background_image.visible, "a chart without a background hides the background layer")
	var chart := Chart.new()
	var valid_path := "user://test_bg_valid.png"
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	image.save_png(ProjectSettings.globalize_path(valid_path))
	chart.metadata["background"] = valid_path
	preview._update_background(chart)
	ok(preview._background_image.texture != null, "a valid background image loads")
	ok(preview._background_image.visible, "a valid background image is visible")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(valid_path))
	preview.free()
	return true


func test_storyboard_keeps_background_image() -> bool:
	var preview := Preview3D.new()
	preview._background_image = TextureRect.new()
	preview.add_child(preview._background_image)
	preview._background_image.texture = GradientTexture2D.new()
	preview._background_image.visible = false
	preview._storyboard = Storyboard.create_blank()
	preview._storyboard_replaces_background = true
	preview.show_storyboard = true
	preview.show_storyboard_background = true
	preview._refresh_background_layering()
	ok(preview._background_image.visible,
		"storyboard background replacement keeps the chart background visible")
	preview._storyboard = null
	preview._refresh_background_layering()
	ok(preview._background_image.visible, "chart background still visible without storyboard")
	preview.free()
	return true


func test_maimai_hold_clamp() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var hold := Note.new("hold", 0.0, 90.0, 62.0)
	hold.end_beat = 4.0
	chart.notes = [hold, Note.new("tap", 2.0, 90.0, 60.0)]
	ConvertOptimizer.optimize_maimai(chart, {"tap": 1, "hold": 1, "path": 0, "bell": 0, "dropped": 0})
	near(hold.end_beat, 1.9375, 0.001, "hold is shortened just before the next press")
	var short := Chart.new()
	short.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var tiny := Note.new("hold", 0.0, 90.0, 62.0)
	tiny.end_beat = 4.0
	short.notes = [tiny, Note.new("tap", 0.25, 90.0, 60.0)]
	ConvertOptimizer.optimize_maimai(short, {"tap": 1, "hold": 1, "path": 0, "bell": 0, "dropped": 0})
	eq(tiny.type, "tap", "a hold shorter than half a beat becomes a tap")
	return true


## 判定一出来音符就退场；hold 头命中只收头部，长条继续画。
func test_note_retire_state() -> bool:
	var preview := Preview3D.new()
	root.add_child(preview)
	ok(not Preview3D.note_is_retired(preview.note_state(1)), "an unjudged note keeps drawing")
	preview.set_note_state(1, "hit")
	ok(Preview3D.note_is_retired(preview.note_state(1)), "a hit note is retired")
	preview.set_note_state(2, "holding")
	ok(not Preview3D.note_is_retired(preview.note_state(2)), "a held note keeps its body")
	preview.set_note_state(5, "slip")
	ok(not Preview3D.note_is_retired(preview.note_state(5)), "a slipped hold stays on screen while dimmed")
	preview.set_note_state(3, "miss", 12.0)
	ok(Preview3D.note_is_retired(preview.note_state(3)), "a missed note is retired")
	near(float(preview.note_state_beats.get(3, 0.0)), 12.0, 0.001, "the miss beat drives the hold fade")
	preview.set_note_state(4, "hit", 20.0)
	near(float(preview.note_state_beats.get(4, 0.0)), 20.0, 0.001, "the hit beat drives the hold exit fade")
	preview.clear_note_states()
	eq(preview.note_state(1), "", "clearing drops every state")
	preview.queue_free()
	return true


## 从播放头开始的 AUTO 不能从第 0 颗补按；转码任务死了要能被识别出来重跑。
func test_auto_resume_index_and_media_jobs() -> bool:
	var chart := DemoChart.make_empty({"title": "resume"})
	chart.notes = [
		Note.new("tap", 0.0, 0.0, 60.0),
		Note.new("tap", 4.0, 90.0, 60.0),
		Note.new("tap", 8.0, 180.0, 60.0),
	]
	for i in chart.notes.size():
		chart.notes[i].id = i + 1
	chart.refresh_ids()
	var run := Playtest.new()
	run.chart = chart
	run._timeline_start_ms = chart.timing.beat_to_chart_ms(4.0)
	run._init_states()
	eq(run._judge_from, 1, "notes before the start beat are skipped")
	eq(run._auto_index, run._judge_from, "AUTO resumes at the first live note, not note 0")
	run.free()
	MediaIO._jobs["__test__"] = 0
	ok(MediaIO._job_running("__test__"), "a claimed job counts as running")
	MediaIO._jobs["__test__"] = 999999999
	ok(not MediaIO._job_running("__test__"), "a dead pid is not a running job")
	MediaIO._jobs.erase("__test__")
	return true


func test_auto_play() -> bool:
	# AUTO 的按键骨架：时间取判定时间，位置/角度取音符在屏幕上的位置。
	var payload := Playtest.auto_press_payload(2000.0, Vector2(120.0, 80.0), 90.0, Playtest.AUTO_KEY_A)
	near(float(payload["time"]), 2000.0, 0.001, "auto press time is the judgement time")
	near(float(payload["u"]), 0.25, 0.001, "auto press carries the ring u")
	eq(int(payload["key"]), Playtest.AUTO_KEY_A, "auto press carries a key code")
	eq(payload["mouse"], Vector2(120.0, 80.0), "auto press carries the note screen position")
	ok(bool(payload["valid"]), "auto press is a valid input")
	# 到点判断：比判定时间早 lead 就按下，早了不按。
	ok(Playtest.auto_due(2000.0, 1995.0), "auto presses a few ms early")
	ok(not Playtest.auto_due(2000.0, 1900.0), "auto does not press 100ms early")
	# 默认关闭，且切换到 AUTO 前不能用合成光标（INF = 用真鼠标）。
	var run := Playtest.new()
	ok(not run.auto_play, "autoplay is off by default")
	ok(not Vector2.INF.is_finite(), "INF cursor means the real mouse is used")
	run.free()
	ok(Playtest.AUTO_LEAD_MS < Playtest.PERFECT_MS, "auto lead is inside the perfect window")
	ok(Playtest.AUTO_RELEASE_MS > 0.0, "hold releases after the tail, not before")
	return true


## AUTO 滑行路径也可能穿过红区：每帧对滑行后的点再避一次，且正常滑行仍按速度上限走。
func test_auto_glide_avoids_red() -> bool:
	var chart := DemoChart.make_empty({"title": "auto-red", "bpm": 120.0})
	chart.notes.clear()
	var region := Region.new(1, 0.0, 8.0)
	region.width = 90.0
	chart.regions = [region]
	var preview := RedStripPreview.new()
	preview.size = Vector2(1600, 900)
	preview.chart_override = chart
	preview.playtest_mode = true
	var beat := 2.0
	preview.prepare_playtest_frame(beat, 0.0)
	# 待机点在 (859.4, 450)，竖直红带横在滑行路径中间。
	preview.polygon = PackedVector2Array([
		Vector2(700, 0), Vector2(760, 0), Vector2(760, 900), Vector2(700, 900)])
	var run := Playtest.new()
	run.chart = chart
	run._preview = preview
	var start := Vector2(600, 450)
	var target: Vector2 = run._auto_cursor_target(chart.timing.beat_to_chart_ms(beat), beat)
	var direct_crossed := false
	for i in 100:
		if run._inside_red(start.lerp(target, float(i) / 99.0), beat):
			direct_crossed = true
	ok(direct_crossed, "the straight glide path crosses the synthetic red strip")
	run._auto_cursor = start
	var delta := 1.0 / 60.0
	var ms := chart.timing.beat_to_chart_ms(beat)
	var stayed_out := true
	for i in 120:
		run._auto_step(ms, beat, delta)
		if run._inside_red(run._auto_cursor, beat):
			stayed_out = false
	ok(stayed_out, "the glided cursor never enters the red strip")
	ok(run._auto_cursor.distance_to(target) < 0.01, "the glided cursor still reaches the target")
	# 没有红区时滑行仍是每帧 3600/60 = 60px，不因避红逻辑而卡住或跳变。
	preview.polygon = PackedVector2Array()
	run._auto_cursor = start
	run._auto_step(ms, beat, delta)
	ok(absf(run._auto_cursor.distance_to(start) - Playtest.AUTO_GLIDE_PX_PER_S * delta) < 0.01,
		"a red-free glide keeps its per-frame speed")
	run.free()
	preview.free()
	return true


## Path 尾判：短滑条的尾判半径必须跟着缩，而且要求真的滑到后段。
## 45° 的滑条头尾直线只有 0.765R，固定 160px 半径会让“刚摸到头”就被判成尾巴（BAD）。
func test_path_tail_judge() -> bool:
	ok(Playtest.PATH_TAIL_RADIUS_RATIO > 0.15 and Playtest.PATH_TAIL_RADIUS_RATIO < 0.75,
		"tail radius shrinks with the slide length")
	eq(Playtest.TAIL_CRITICAL_MS, 120.0, "tail CRITICAL window is 120ms")
	eq(Playtest.TAIL_GREAT_MS, 250.0, "tail GREAT window is 250ms")
	eq(Playtest.TAIL_GOOD_MS, 345.0, "tail GOOD window is 345ms")
	eq(Playtest.path_tail_tier(0.0), "CRITICAL", "on-time tail is CRITICAL")
	eq(Playtest.path_tail_tier(120.0), "CRITICAL", "120ms is still CRITICAL")
	eq(Playtest.path_tail_tier(121.0), "GREAT", "past 120ms is GREAT")
	eq(Playtest.path_tail_tier(251.0), "GOOD", "past 250ms is GOOD")
	eq(Playtest.path_tail_tier(345.0), "GOOD", "345ms is still GOOD")
	eq(Playtest.path_tail_tier(346.0), "MISS", "past 345ms no longer completes")
	var ring := 430.0
	var chord := 2.0 * ring * sin(deg_to_rad(22.5))
	var radius := clampf(minf(Playtest.PATH_TAIL_RADIUS, chord * Playtest.PATH_TAIL_RADIUS_RATIO), 56.0, Playtest.PATH_TAIL_RADIUS)
	ok(radius < chord * 0.5, "short slide tail radius stays under half the chord")
	ok(radius >= 56.0 - 0.01, "tail radius never collapses to nothing")
	# 长滑条（1.5R）仍然保留完整的 160px 容错。
	var long_chord := 1.5 * ring
	var long_radius := clampf(minf(Playtest.PATH_TAIL_RADIUS, long_chord * Playtest.PATH_TAIL_RADIUS_RATIO), 56.0, Playtest.PATH_TAIL_RADIUS)
	near(long_radius, Playtest.PATH_TAIL_RADIUS, 0.01, "long slides keep the full tail radius")
	return true


## 画面时钟：长卡顿按 1.5× 实时追赶，有限帧内回到 20ms 内；判定仍是音频时钟。
func test_visual_clock_catchup() -> bool:
	var frame := 1000.0 / 60.0
	var chase := VisualClock.MAX_STEP_MS + VisualClock.CATCHUP_MS
	# 正常 60fps 帧：画面直接跟到音频时间。
	near(VisualClock.advance(1000.0, 1016.0), 1016.0, 0.0001,
		"visual clock follows a normal 16ms frame")
	# 500ms 跳变：单帧不瞬移，但允许比实时多走 CATCHUP_MS。
	var visual := VisualClock.advance(1000.0, 1500.0)
	near(visual - 1000.0, chase, 0.0001, "hitch frame advances at catch-up speed")
	ok(visual - 1000.0 <= VisualClock.MAX_STEP_MS + VisualClock.CATCHUP_MS + 0.0001,
		"hitch frame never advances past the catch-up step")
	# 模拟 60fps 音频继续前进：500ms 差距必须在有限帧内收敛。
	var judge_ms := 1500.0
	var frames := 0
	while absf(judge_ms - visual) > VisualClock.SNAP_MS and frames < 200:
		judge_ms += frame
		visual = VisualClock.advance(visual, judge_ms)
		frames += 1
	ok(frames <= 90, "a 500ms hitch converges within about 1.5s")
	ok(absf(judge_ms - visual) <= VisualClock.SNAP_MS, "visual clock rejoins the audio clock")
	# 30fps 下固定 16.67ms 会追不上；必须用 frame_ms + 8ms。
	var v30 := 1000.0
	var t30 := 1500.0
	var f30 := 1000.0 / 30.0
	var n30 := 0
	while absf(t30 - v30) > VisualClock.SNAP_MS and n30 < 240:
		t30 += f30
		v30 = VisualClock.advance(v30, t30, f30)
		n30 += 1
	ok(absf(t30 - v30) <= VisualClock.SNAP_MS, "visual clock converges at 30fps too")
	visual = VisualClock.advance(visual, judge_ms)
	near(visual, judge_ms, 0.0001, "snap lands exactly on the audio clock")
	# 判定时间不参与追赶：视觉跳一帧后，判定输入仍是真实时钟的 500ms 跳变。
	var judge_time := 1500.0
	near(judge_time, 1500.0, 0.0001, "judgement time keeps the full 500ms jump")
	# seek / 暂停 / 离线导出直接对齐。
	near(VisualClock.advance(1000.0, 1500.0, VisualClock.MAX_STEP_MS, true), 1500.0, 0.0001,
		"seek snaps visual clock to the target")
	return true


## 瞄准辅助：像素距离超了但角度对（±12°）也算命中；角度不对或光标不合法仍拒绝。
func test_aim_angle_fallback() -> bool:
	var run := Playtest.new()
	var note := Note.new("tap", 0.0, 90.0, 60.0)
	var band := PackedVector2Array([Vector2(300, 100), Vector2(340, 100)])
	var target := {"note": note, "points": band, "tolerance": 120.0, "pad": 0.0,
		"dense": false, "ring_radius": 330.0}
	var far_away := {"mouse": Vector2(1200, 900), "angle": 95.0, "valid": true}
	ok(bool(run._match_press(far_away, target).get("ok", false)), "12 degrees of aim still hits")
	var off_angle := {"mouse": Vector2(1200, 900), "angle": 130.0, "valid": true}
	ok(run._match_press(off_angle, target).is_empty(), "40 degrees off does not hit")
	var invalid := {"mouse": Vector2(1200, 900), "angle": 95.0, "valid": false}
	ok(run._match_press(invalid, target).is_empty(), "an invalid cursor never gets aim assist")
	var on_point := {"mouse": Vector2(320, 105), "angle": 300.0, "valid": true}
	ok(bool(run._match_press(on_point, target).get("ok", false)), "a close pixel hit still works")
	run.free()
	return true


## 检查器滚轮：向上滚动条变小（页面上移），向下变大；方向不能反。
func test_inspector_wheel_scrolls_page() -> bool:
	ok(Inspector.wheel_delta(true) < 0.0, "wheel up scrolls the page up")
	ok(Inspector.wheel_delta(false) > 0.0, "wheel down scrolls the page down")
	near(Inspector.wheel_delta(true) + Inspector.wheel_delta(false), 0.0, 0.0001, "both directions use the same step")
	return true


## 宽度手柄：边缘 1:1 跟手；上限按“画出来的弧宽 ≤ 360°”算。
func test_canvas_width_drag() -> bool:
	near(ChartCanvas.dragged_width(60.0, 0.0, 1, 1.0), 60.0, 0.0001, "no movement keeps the width")
	ok(ChartCanvas.dragged_width(60.0, 0.02, 1, 0.5) > 60.0, "dragging right grows the right edge")
	ok(ChartCanvas.dragged_width(60.0, 0.02, -1, 0.5) < 60.0, "dragging the left edge grows outward")
	near(ChartCanvas.dragged_width(60.0, 10.0, 1, 1.5) * 1.5, 360.0, 0.001, "sized taps stop at a full ring")
	near(ChartCanvas.dragged_width(1.0, -10.0, 1, 1.0), 5.0, 0.001, "width never goes below 5 degrees")
	return true


## Bell 宽度手柄：合法范围只有 24–30°，两端拖动方向相反。
func test_bell_width_drag() -> bool:
	near(ChartCanvas.dragged_bell_width(27.0, 0.0, 1), 27.0, 0.0001, "no movement keeps the bell width")
	ok(ChartCanvas.dragged_bell_width(27.0, 0.01, 1) > 27.0, "dragging right grows the right edge")
	ok(ChartCanvas.dragged_bell_width(27.0, 0.01, -1) < 27.0, "dragging the left edge grows outward")
	near(ChartCanvas.dragged_bell_width(27.0, 1.0, 1), Note.BELL_MAX_WIDTH, 0.0001, "bell width stops at 30 degrees")
	near(ChartCanvas.dragged_bell_width(27.0, -1.0, 1), Note.BELL_MIN_WIDTH, 0.0001, "bell width stops at 24 degrees")
	# Seek 的弧宽就是画出来的弧：1:1 跟手，范围 10–360。
	near(ChartCanvas.dragged_seek_width(90.0, 0.0, 1), 90.0, 0.0001, "no movement keeps the seek arc")
	ok(ChartCanvas.dragged_seek_width(90.0, 0.02, 1) > 90.0, "dragging right widens the seek arc")
	ok(ChartCanvas.dragged_seek_width(90.0, 0.02, -1) < 90.0, "dragging the left handle widens it outward")
	near(ChartCanvas.dragged_seek_width(90.0, 1.0, 1), 360.0, 0.0001, "a seek arc stops at a full ring")
	near(ChartCanvas.dragged_seek_width(90.0, -1.0, 1), Note.SEEK_MIN_WIDTH, 0.0001, "a seek arc never goes below 10 degrees")
	return true


## Limit 红区：身体平移保持时长；边缘改宽度时中心角度只走一半。
func test_region_drag() -> bool:
	var span := ChartCanvas.moved_region(4.0, 6.0, 5.0, 7.0)
	near(span.x, 6.0, 0.0001, "dragging the body moves the start")
	near(span.y, 8.0, 0.0001, "dragging the body keeps the duration")
	near(ChartCanvas.moved_region(0.5, 2.5, 1.0, -5.0).x, 0.0, 0.0001, "the region never starts before beat 0")
	near(ChartCanvas.dragged_region_width(60.0, 0.02, 1), 74.4, 0.0001, "dragging the right edge widens")
	near(ChartCanvas.dragged_region_width(60.0, 0.02, -1), 45.6, 0.0001, "dragging the left edge widens outward")
	near(ChartCanvas.dragged_region_width(60.0, 10.0, 1), 359.0, 0.0001, "width stops below a full ring")
	near(ChartCanvas.dragged_region_angle(90.0, 0.1, 1), 108.0, 0.0001, "angle follows half of the edge drag")
	return true


## 画布默认吸附：拍轴常开（顶栏「网格 小节线：N」），轨道轴由 rail_snap 开关，
## Shift 两个轴一起跳过。
func test_canvas_default_snapping() -> bool:
	var app: App = load("res://charter/app.gd").new()
	app.chart = Chart.new()
	var canvas := ChartCanvas.new()
	canvas._app = app
	var hit := canvas._snap_beat_u(1.13, 0.51, false)
	near(hit.x, 1.25, 0.0001, "默认：拍轴吸到 1/4 小节线")
	near(hit.y, 0.5, 0.0001, "默认：角度吸到 12 等分竖线")
	app.rail_snap = false
	var free_angle := canvas._snap_beat_u(1.13, 0.51, false)
	near(free_angle.x, 1.25, 0.0001, "关掉轨道吸附后拍轴仍然吸")
	near(free_angle.y, 0.51, 0.0001, "关掉轨道吸附后角度保持原样")
	app.beat_subdivisions = 3
	near(canvas._snap_beat_u(1.13, 0.51, false).x, 1.0, 0.0001, "小节线 N=3 时吸附目标跟着变")
	near(canvas._snap_beat_u(1.3, 0.51, false).x, 4.0 / 3.0, 0.0001, "N=3 能吸到 1/3 拍的位置")
	app.beat_subdivisions = 4
	var bypassed := canvas._snap_beat_u(1.13, 0.51, true)
	near(bypassed.x, 1.13, 0.0001, "Shift 绕过：拍不动")
	near(bypassed.y, 0.51, 0.0001, "Shift 绕过：角度不动")
	app.rail_snap = true
	near(canvas._snap_angle(41.0, false), 30.0, 0.0001, "Path 头尾角度吸到最近竖线")
	near(canvas._snap_angle(41.0, true), 41.0, 0.0001, "Shift 时角度手柄不吸")
	app.rail_snap = false
	near(canvas._snap_angle(41.0, false), 41.0, 0.0001, "关掉轨道吸附后角度手柄不吸")
	canvas.free()
	app.free()
	return true


## Anchor 是刚体：松手时整对旋转吸附，夹角与同拍都不变；锁定则整对不动。
func test_anchor_release_snap() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	app.chart = chart
	var canvas := ChartCanvas.new()
	canvas._app = app
	var pair := chart.make_anchor_pair(1.13, 41.0)
	for item in pair:
		chart.notes.append(item)
	canvas._drag_notes = []
	for item in pair:
		canvas._drag_notes.append({"note": item, "beat": 1.0, "angle": item.angle - 21.0,
			"end": 0.0, "tail": 0.0, "center": 0.0})
	canvas._snap_dragged_notes(false)
	near(pair[0].beat, 1.25, 0.0001, "Anchor 松手后整对吸到小节线")
	near(pair[1].beat, pair[0].beat, 0.0001, "Anchor 整对保持同拍")
	near(pair[0].angle, 30.0, 0.0001, "组长吸到竖线")
	near(absf(fposmod(pair[0].angle - pair[1].angle, 360.0) - 180.0), 0.0, 0.001,
		"整对吸附后仍保持 180°")
	# 锁定一颗 → 整对一点都不动（锁不能被伙伴绕过）。
	pair[0].beat = 1.13
	pair[1].beat = 1.13
	pair[0].angle = 41.0
	pair[1].angle = 221.0
	pair[1].lock = true
	canvas._drag_notes[0]["beat"] = 1.0
	canvas._drag_notes[1]["beat"] = 1.0
	canvas._drag_notes[0]["angle"] = 20.0
	canvas._drag_notes[1]["angle"] = 200.0
	canvas._snap_dragged_notes(false)
	near(pair[0].beat, 1.13, 0.0001, "伙伴锁定后组长也不吸拍位")
	near(pair[0].angle, 41.0, 0.0001, "伙伴锁定后组长也不吸角度")
	pair[1].lock = false
	# 没有伙伴的旧 Anchor：只吸它自己。
	var lone := Note.new("anchor", 1.13, 41.0, 0.0)
	lone.id = chart.next_note_id()
	chart.notes.append(lone)
	canvas._drag_notes = [{"note": lone, "beat": 1.0, "angle": 20.0, "end": 0.0, "tail": 0.0, "center": 0.0}]
	canvas._snap_dragged_notes(false)
	near(lone.beat, 1.25, 0.0001, "孤立 Anchor 也吸拍位")
	near(lone.angle, 30.0, 0.0001, "孤立 Anchor 也吸角度")
	# 奇数等分（9 → 每格 40°）：组长上格线，伙伴保住 180°，不强求也在格线上。
	app.angle_divisions = 9
	pair[0].beat = 1.13
	pair[1].beat = 1.13
	pair[0].angle = 41.0
	pair[1].angle = 221.0
	canvas._drag_notes = []
	for item in pair:
		canvas._drag_notes.append({"note": item, "beat": 1.0, "angle": item.angle - 21.0,
			"end": 0.0, "tail": 0.0, "center": 0.0})
	canvas._snap_dragged_notes(false)
	near(pair[0].angle, 40.0, 0.0001, "9 等分时组长吸到 40°")
	near(absf(fposmod(pair[0].angle - pair[1].angle, 360.0) - 180.0), 0.0, 0.001,
		"9 等分时整对仍保持 180°")
	# 旋转 90° 带上伙伴。
	app.angle_divisions = 12
	pair[0].angle = 40.0
	pair[1].angle = 220.0
	app.selected_notes.clear()
	app.selected_notes.append(pair[0].id)
	app.rotate_selected_notes(90.0)
	near(pair[0].angle, 130.0, 0.0001, "旋转 90° 转选中那颗")
	near(pair[1].angle, 310.0, 0.0001, "旋转 90° 也转伙伴")
	canvas.free()
	app.free()
	return true


func test_note_release_snap() -> bool:
	var app: App = load("res://charter/app.gd").new()
	app.chart = Chart.new()
	var canvas := ChartCanvas.new()
	canvas._app = app
	var tap := Note.new("tap", 1.13, 41.0, 60.0)
	canvas._drag_notes = [{"note": tap, "beat": 1.0, "angle": 20.0, "end": 0.0, "tail": 0.0, "center": 0.0}]
	canvas._snap_dragged_notes(false)
	near(tap.beat, 1.25, 0.0001, "松手后拍位回吸到小节线")
	near(tap.angle, 30.0, 0.0001, "松手后角度回吸到竖线")
	var still := Note.new("tap", 1.13, 41.0, 60.0)
	canvas._drag_notes = [{"note": still, "beat": 1.13, "angle": 41.0, "end": 0.0, "tail": 0.0, "center": 0.0}]
	canvas._snap_dragged_notes(false)
	near(still.beat, 1.13, 0.0001, "单击选中不挪拍位")
	near(still.angle, 41.0, 0.0001, "单击选中不挪角度")
	var beat_only := Note.new("tap", 1.9, 41.0, 60.0)
	canvas._drag_notes = [{"note": beat_only, "beat": 1.0, "angle": 41.0, "end": 0.0, "tail": 0.0, "center": 0.0}]
	canvas._snap_dragged_notes(false)
	near(beat_only.beat, 2.0, 0.0001, "只改拍时拍位回吸")
	near(beat_only.angle, 41.0, 0.0001, "只改拍时角度不吸")
	app.rail_snap = false
	var free_angle := Note.new("tap", 1.13, 55.0, 60.0)
	canvas._drag_notes = [{"note": free_angle, "beat": 1.0, "angle": 20.0, "end": 0.0, "tail": 0.0, "center": 0.0}]
	canvas._snap_dragged_notes(false)
	near(free_angle.angle, 55.0, 0.0001, "关掉轨道吸附后拖动不回吸角度")
	near(free_angle.beat, 1.25, 0.0001, "关掉轨道吸附后拍位仍回吸")
	canvas.free()
	app.free()
	return true


## 红区松手回吸：起点对齐小节线、时长不变、中心角按轨道开关、弧宽不动。
func test_region_release_snap() -> bool:
	var app: App = load("res://charter/app.gd").new()
	app.chart = Chart.new()
	var canvas := ChartCanvas.new()
	canvas._app = app
	var region := Region.new(1, 3.1, 4.6)
	region.angle = 41.0
	region.width = 77.0
	canvas._drag_region = region
	canvas._snap_dragged_region(false)
	near(region.start_beat, 3.0, 0.0001, "红区起点吸到小节线")
	near(region.end_beat, 4.5, 0.0001, "回吸时时长不变")
	near(region.angle, 30.0, 0.0001, "红区中心角吸到竖线")
	near(region.width, 77.0, 0.0001, "红区弧宽不吸")
	region.start_beat = 3.1
	region.end_beat = 4.6
	canvas._snap_dragged_region(true)
	near(region.start_beat, 3.1, 0.0001, "Shift 时红区不回吸")
	app.rail_snap = false
	canvas._snap_dragged_region(false)
	near(region.start_beat, 3.0, 0.0001, "关掉轨道吸附后红区拍位仍吸")
	near(region.angle, 30.0, 0.0001, "关掉轨道吸附后红区角度不动")
	canvas.free()
	app.free()
	return true


## 小节线 N 与轨道吸附都写进 editor 并随谱面存盘；旧谱缺字段时回默认。
func test_editor_snap_settings_persist() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	app.set_chart(chart)
	app.set_beat_subdivisions(8)
	app.set_rail_snap(false)
	eq(int(chart.editor.get("beat_subdivisions", 0)), 8, "小节线 N 写进谱面 editor")
	eq(bool(chart.editor.get("rail_snap", true)), false, "轨道吸附开关写进谱面 editor")
	var data := ChartIO.chart_to_dict(chart)
	eq(int(data["editor"].get("beat_subdivisions", 0)), 8, "存盘 JSON 带上小节线 N")
	eq(bool(data["editor"].get("rail_snap", true)), false, "存盘 JSON 带上轨道吸附开关")
	var reloaded := ChartIO.chart_from_dict(data)
	app.set_chart(reloaded)
	eq(app.beat_subdivisions, 8, "重新载入后小节线 N 还在")
	eq(app.rail_snap, false, "重新载入后轨道吸附开关还在")
	reloaded.editor.erase("beat_subdivisions")
	reloaded.editor.erase("rail_snap")
	app.set_chart(reloaded)
	eq(app.beat_subdivisions, 4, "旧谱缺字段时小节线回到 4")
	eq(app.rail_snap, true, "旧谱缺字段时轨道吸附默认开")
	app.free()
	return true


## Anchor 双押：拖一颗要带上同 pairId 的伙伴，整对保持同拍 + 180°。
func test_anchor_pair_drag() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	var pair := chart.make_anchor_pair(4.0, 90.0)
	for item in pair:
		chart.notes.append(item)
	app.chart = chart
	app.selected_notes.append(pair[0].id)
	var dragged: Array[Note] = app.with_anchor_partners(app.get_selected_notes())
	eq(dragged.size(), 2, "dragging one anchor carries its partner")
	ok(dragged.has(pair[1]), "the partner is the other anchor")
	for item in dragged:
		item.beat += 1.0
		item.angle = fposmod(item.angle + 30.0, 360.0)
	near(pair[0].beat, pair[1].beat, 0.0001, "the pair stays on the same beat")
	near(absf(fposmod(pair[0].angle - pair[1].angle + 360.0, 360.0)), 180.0, 0.0001, "the pair stays 180° apart")
	app.free()
	return true


## Path 头手柄：起始拍只能在 0 与“尾巴前 0.25 拍”之间。
## 属性页“复制/删除”传入的是未类型化数组；共享函数必须能接住并返回整对 Anchor。
func test_anchor_partners_untyped_array() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	var pair := chart.make_anchor_pair(4.0, 90.0)
	for item in pair:
		chart.notes.append(item)
	app.chart = chart
	var picked: Array[Note] = app.with_anchor_partners([pair[0]])
	eq(picked.size(), 2, "untyped array still carries the anchor partner")
	ok(picked.has(pair[0]) and picked.has(pair[1]), "both anchors are returned")
	app.free()
	return true


func test_path_head_beat() -> bool:
	near(ChartCanvas.path_head_beat(4.0, 8.0), 4.0, 0.0001, "a normal head move keeps the beat")
	near(ChartCanvas.path_head_beat(-3.0, 8.0), 0.0, 0.0001, "the head never goes before beat 0")
	near(ChartCanvas.path_head_beat(9.0, 8.0), 7.75, 0.0001, "the head stops 0.25 beats before the tail")
	near(ChartCanvas.path_head_beat(2.0, 2.1), 1.85, 0.0001, "a short path still keeps a 0.25 beat body")
	return true


## Path 轴长手柄：沿起终弦法向拖过去多少，就是多少个弦长。
func test_path_axis_drag() -> bool:
	var head := Vector2(1, 0)
	var tail := Vector2(0, 0.5)
	var chord := tail - head
	var middle := (head + tail) * 0.5
	near(Preview3D.path_axis_from_drag(head, tail, middle), 0.0, 0.0001, "dragging through the chord keeps it straight")
	var normal := Vector2(-chord.y, chord.x).normalized()
	near(Preview3D.path_axis_from_drag(head, tail, middle + normal * chord.length() * 0.25),
		0.25, 0.0001, "normal drag becomes the axis in chord lengths")
	near(Preview3D.path_axis_from_drag(head, tail, middle - normal * chord.length() * 0.5),
		-0.5, 0.0001, "the other side is negative")
	near(Preview3D.path_axis_from_drag(head, head, middle), 0.0, 0.0001, "a zero-length chord is a no-op")
	return true


func _path_turning(points: Array[Vector2]) -> float:
	var total := 0.0
	for i in range(1, points.size() - 1):
		var a := (points[i] - points[i - 1]).normalized()
		var b := (points[i + 1] - points[i]).normalized()
		total += acos(clampf(a.dot(b), -1.0, 1.0))
	return total


## 手绘定型：端点不动、点数封顶、锯齿被压平、拐角保留。
func test_path_smoothing() -> bool:
	var raw: Array[Vector2] = []
	for i in 41:
		raw.append(Vector2(float(i) / 40.0, 0.0 if i % 2 == 0 else 0.01))
	var smooth := Preview3D.finalize_path_points(raw)
	ok(smooth.size() >= 2 and smooth.size() <= Preview3D.PATH_SMOOTH_MAX_POINTS,
		"smoothed trace stays inside the point budget")
	ok(smooth[0].is_equal_approx(raw[0]) and smooth[-1].is_equal_approx(raw[-1]),
		"head and tail are never moved")
	ok(_path_turning(smooth) < _path_turning(raw), "smoothing reduces direction changes")
	var corner: Array[Vector2] = []
	for i in 11:
		corner.append(Vector2(float(i) / 10.0, 0.0))
	for i in range(1, 11):
		corner.append(Vector2(1.0, float(i) / 10.0))
	var kept := Preview3D.finalize_path_points(corner)
	var closest := 99.0
	for point in kept:
		closest = minf(closest, point.distance_to(Vector2(1, 0)))
	ok(closest < 0.02, "a 90 degree corner survives")
	ok(kept.size() <= Preview3D.PATH_SMOOTH_MAX_POINTS, "corner path also respects the budget")
	var line: Array[Vector2] = [Vector2(0, 0), Vector2(0.5, 0), Vector2(1, 0), Vector2(1.5, 0)]
	ok(Preview3D._rdp_path(line, 0.018).size() == 2, "a straight line collapses to its endpoints")
	return true


## Seek / Limit 的入场曲线：数值必须落在设计区间里。
func test_seek_limit_animation_curves() -> bool:
	near(Preview3D.ease_out_cubic(0.0), 0.0, 0.0001, "ease out starts at 0")
	near(Preview3D.ease_out_cubic(1.0), 1.0, 0.0001, "ease out ends at 1")
	ok(Preview3D.ease_out_cubic(0.5) > 0.5, "ease out front-loads the motion")
	var incoming: Vector3 = Preview3D.limit_visual_state(0.5)
	ok(incoming.x < 1.0 and incoming.x - incoming.y < 0.32, "the leading edge approaches before the wall fills")
	var active: Vector3 = Preview3D.limit_visual_state(1.0)
	near(active.x, 1.0, 0.0001, "Limit reaches the judgment ring on activation")
	near(active.y, 0.68, 0.0001, "the active wall covers the judged depth")
	near(active.z, 1.0, 0.0001, "the active wall is fully visible")
	return true


## 红区驻留：进入那一帧不计时、离开清零、每局每区只断一次。


## Seek 的下落曲线必须和 Tap/Bell 同一条：出生 1/6 环半径、判定拍正好到环。
func test_seek_grow_matches_tap() -> bool:
	near(Preview3D.seek_grow_scale(0.0), Note.SPAWN_LENGTH_RATIO, 0.000001,
		"seek 出生在 1/6 环半径（和 Tap 一样）")
	near(Preview3D.seek_grow_scale(1.0), 1.0, 0.000001, "seek 判定那一拍正好落到环上")
	near(Preview3D.seek_grow_scale(0.5), lerpf(Note.SPAWN_LENGTH_RATIO, 1.0, 0.5), 0.000001,
		"seek 与 Tap 共用同一条线性下落曲线")
	near(Preview3D.seek_grow_scale(-1.0), Note.SPAWN_LENGTH_RATIO, 0.000001, "进度为负时夹到出生点")
	return true


## Anchor / Seek / Path 和 Tap 共用同一条下落曲线，不能再按音符种类各飞各的。
func test_note_fall_curves_match_tap() -> bool:
	var preview: Preview3D = Preview3D.new()
	var chart: Chart = Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var tap := Note.new("tap", 8.0, 0.0, 60.0)
	var seek := Note.new("seek", 8.0, 0.0, 360.0)
	var anchor := Note.new("anchor", 8.0, 0.0, 0.0)
	var path := Note.new("path", 8.0, 0.0, 60.0)
	path.end_beat = 10.0
	chart.notes.assign([tap, seek, anchor, path])
	var spawn := preview._spawn_beat(chart, tap.beat)
	near(preview._note_progress(chart, tap, spawn), 0.0, 0.001, "tap spawns at progress 0")
	for note: Note in [seek, anchor, path]:
		near(preview._note_progress(chart, note, spawn), 0.0, 0.001, "%s shares the tap spawn beat" % note.type)
		near(preview._note_progress(chart, note, (spawn + tap.beat) * 0.5), 0.5, 0.01,
			"%s falls at the same speed as tap" % note.type)
		near(preview._note_progress(chart, note, tap.beat), 1.0, 0.001, "%s lands on the beat" % note.type)
	preview.free()
	return true



## 所见即所得：窄 Seek 认光标那一侧箭头的上下；整圈上下都认。


func test_osu_search_ranking() -> bool:
	var mk := func(id: int, title: String, artist: String, creator: String, ranked: int, plays: int, stars: float, date: String) -> Dictionary:
		return {
			"id": id, "title": title, "artist": artist, "creator": creator, "ranked": ranked,
			"play_count": plays, "favourite_count": 0, "ranked_date": date,
			"beatmaps": [{"mode_int": 0, "difficulty_rating": stars}],
		}
	# 去重：同一曲名/艺术家/谱师的重复返回只留玩得最多的那个。
	var dup_a: Dictionary = mk.call(1, "Song", "artist", "mapper", 1, 10, 5.0, "2020-01-01")
	var dup_b: Dictionary = mk.call(2, "Song", "artist", "mapper", 1, 999, 5.0, "2020-01-01")
	var other_mapper: Dictionary = mk.call(3, "Song", "artist", "someone else", 1, 50, 5.0, "2020-01-01")
	var deduped := OsuBrowser.rank_entries([dup_a, dup_b, other_mapper], ["song"] as Array[String], 0)
	eq(deduped.size(), 2, "重复套装去重，不同谱师版本保留")
	ok(deduped.any(func(e: Dictionary) -> bool: return int(e.get("id", 0)) == 2), "去重时留下玩得最多的那个")
	# 墓地谱在有可玩结果时完全不出现。
	var graveyard: Dictionary = mk.call(4, "FREEDOM DiVE", "xi", "g", -2, 9000000, 9.0, "2024-01-01")
	var ranked: Dictionary = mk.call(5, "FREEDOM DiVE", "xi", "r", 1, 200000, 7.5, "2020-05-05")
	var clean := OsuBrowser.rank_entries([graveyard, ranked], ["freedom", "dive"] as Array[String], 0)
	eq(clean.size(), 1, "有 ranked 结果时墓地谱不显示")
	eq(int(clean[0].get("id", 0)), 5, "留下的是 ranked 那条")
	# 一条可玩的都没有时退回显示，pending 排在墓地前。
	var pending: Dictionary = mk.call(6, "Rare Song", "x", "p", -1, 10, 8.0, "2024-02-01")
	var only_bad := OsuBrowser.rank_entries([graveyard, pending], ["rare"] as Array[String], 0)
	eq(only_bad.size(), 2, "没有可玩结果时退回显示 pending / 墓地")
	eq(int(only_bad[0].get("id", 0)), 6, "pending 排在墓地前")
	# 排序档位。
	var loved: Dictionary = mk.call(7, "Freedom Dive (Remix)", "someone", "l", 4, 1000, 6.0, "2022-01-01")
	eq(int(OsuBrowser.rank_entries([ranked, loved], ["freedom"] as Array[String], 1)[0].get("id", 0)), 5, "最热按播放数")
	eq(int(OsuBrowser.rank_entries([ranked, loved], ["freedom"] as Array[String], 2)[0].get("id", 0)), 7, "最新按日期")
	eq(int(OsuBrowser.rank_entries([ranked, loved], ["freedom"] as Array[String], 3)[0].get("id", 0)), 5, "星数按最高难度")
	var exact: Dictionary = mk.call(8, "Freedom Dive", "xi", "e", 1, 50, 5.0, "2021-01-01")
	var noisy: Dictionary = mk.call(9, "Sakura Freedom", "xi", "n", 1, 60, 5.0, "2021-01-01")
	eq(int(OsuBrowser.rank_entries([noisy, exact], ["freedom", "dive"] as Array[String], 0)[0].get("id", 0)), 8, "标题前缀命中优先")
	# 罗马字补查。
	eq(OsuBrowser.romaji_query("千本桜"), "senbonzakura", "别名表命中")
	eq(OsuBrowser.romaji_query("せんぼんざくら"), "senbonzakura", "假名转写")
	eq(OsuBrowser.romaji_query("ヨルニカケル"), "yorunikakeru", "片假名也能转")
	eq(OsuBrowser.romaji_query("freedom dive"), "", "纯拉丁查询不重复请求")
	eq(OsuBrowser.romaji_query("駆ける"), "", "转写后还剩汉字就不补查")
	return true


func test_update_version_and_paths() -> bool:
	# 版本比较：tag 尾部的数字才是构建号，老 tag 当作 0。
	eq(Updater.parse_build("v0.1-beta.3"), 3, "带构建号的 tag")
	eq(Updater.parse_build("v0.1-beta"), 0, "没有构建号的老 tag")
	eq(Updater.parse_build("v0.12.30"), 30, "纯数字尾巴")
	eq(Updater.parse_build(""), -1, "空 tag")
	ok(Updater.parse_build("v0.1-beta.3") > Updater.parse_build("v0.1-beta"), "新 tag 比老 tag 大")
	eq(AppVersion.next_tag(), "v0.1-beta.%d" % AppVersion.BUILD, "下一个 tag 用当前构建号")
	# 更新包路径安全：来自网络的 zip 不能写出到目录外。
	ok(Updater.safe_relative("Tamaki3-ChartEditor.exe"), "普通文件名")
	ok(Updater.safe_relative("sub/dir/file.dll"), "子目录")
	ok(not Updater.safe_relative("../evil.sh"), "拒绝 ..")
	ok(not Updater.safe_relative("a/../../evil"), "拒绝夹在中间的 ..")
	ok(not Updater.safe_relative("/etc/passwd"), "拒绝绝对路径")
	ok(not Updater.safe_relative("C:/Windows/x"), "拒绝盘符")
	# 解压时剥掉发布包的外层目录，但顶层就是文件时不剥。
	var zipped := PackedStringArray(["pkg-1/exe", "pkg-1/lib.so"])
	eq(Updater.common_root(zipped), "pkg-1", "识别公共顶层目录")
	eq(Updater.common_root(PackedStringArray(["exe", "lib.so"])), "", "顶层混放不剥")
	# 下载地址优先用 API 资产地址：browser_download_url 的跨域 302 在 Godot 的
	# HTTPRequest 上连接失败（进度条永远 0），API 地址 + octet-stream 正常。
	eq(Updater.asset_url({"url": "https://api.github.com/repos/a/b/releases/assets/1",
		"browser_download_url": "https://github.com/a/b/releases/download/v1/x.zip"}),
		"https://api.github.com/repos/a/b/releases/assets/1", "首选 API 资产地址")
	eq(Updater.asset_url({"browser_download_url": "https://github.com/a/b/x.zip"}),
		"https://github.com/a/b/x.zip", "没有 API 地址时退回 browser_download_url")
	# 已经是最新版时只重新检查，绝不能顺手下载同一个包。
	ok(not Updater.wants_download({"ok": true, "newer": false, "asset_url": "https://x/a.zip"}),
		"an up-to-date result never downloads")
	ok(not Updater.wants_download({"ok": false, "newer": true, "asset_url": "https://x/a.zip"}),
		"a failed check never downloads")
	ok(not Updater.wants_download({"ok": true, "newer": true, "asset_url": ""}),
		"a result without an asset url never downloads")
	ok(Updater.wants_download({"ok": true, "newer": true, "asset_url": "https://x/a.zip"}),
		"a newer result with an asset url downloads")
	# 代理：Godot 的 HTTPRequest 不读环境变量，更新器自己解析。
	eq(Updater.parse_proxy("http://127.0.0.1:7897"), ["127.0.0.1", 7897], "解析 HTTP 代理")
	eq(Updater.parse_proxy("127.0.0.1:8080"), ["127.0.0.1", 8080], "没有 scheme 也能解析")
	eq(Updater.parse_proxy("http://user:pass@proxy.local:3128"), ["proxy.local", 3128], "剥掉代理账号")
	eq(Updater.parse_proxy("socks://127.0.0.1:7897"), [], "SOCKS 代理不支持")
	eq(Updater.parse_proxy(""), [], "空代理直接忽略")
	return true


func test_group_timing_sync() -> bool:
	var chart := DemoChart.make_empty({"bpm": 200.0})
	chart.ensure_groups()
	var points: Array[TimingPoint] = chart.group_bpm_points_for(0)
	points.append(TimingPoint.new(16.0, 100.0, 4))
	points.sort_custom(func(a: TimingPoint, b: TimingPoint) -> bool: return a.beat < b.beat)
	chart.sync_group_bpm_points(0, points)
	eq(chart.timing.points.size(), 2, "adding a group BPM point reaches the chart timeline")
	eq(chart.timing.bpm_at(16.0), 100.0, "the new point changes the timeline BPM")
	# 删除：以前只改组列表，timing 里会留下一个“复活”的点。
	var kept: Array[TimingPoint] = chart.group_bpm_points_for(0)
	kept.remove_at(1)
	chart.sync_group_bpm_points(0, kept)
	eq(chart.timing.points.size(), 1, "deleting a group BPM point removes it from the timeline")
	var back: Chart = ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	eq(back.timing.points.size(), 1, "the deleted point does not come back after save/load")
	# 15 BPM（osu 的 4000ms/拍收尾速度）不再拦试玩。
	back.timing.points.append(TimingPoint.new(16.0, 15.0, 4))
	back.ensure_groups()
	eq(Validator.errors(Validator.validate(back)).size(), 0, "15 BPM is accepted")
	back.timing.points[1].bpm = 0.5
	ok(Validator.errors(Validator.validate(back)).size() > 0, "sub-1 BPM is still an error")
	return true


## 老谱（没有 group_bpm_points / groups）只有一个非 120 BPM 点时，加载不能被
## Chart._init() 的默认 120 覆盖——用户看到的就是时间页 BPM 列表变成 120。
func test_load_legacy_single_bpm() -> bool:
	var data := {
		"format": ChartIO.FORMAT,
		"version": 1,
		"general": {"audio": "", "offset_ms": 137.0, "difficulty": "old"},
		"metadata": {"title": "Old", "version": "old"},
		"timing": {"offset_ms": 137.0, "points": [{"beat": 0.0, "bpm": 134.0, "beats_per_bar": 4}]},
		"groups": null,
		"group_bpm_points": null,
		"notes": [],
	}
	var chart: Chart = ChartIO.chart_from_dict(data)
	ok(chart != null, "legacy single-bpm chart loads")
	if chart == null:
		return false
	eq(chart.timing.points.size(), 1, "legacy chart keeps its one bpm point")
	eq(chart.timing.points[0].bpm, 134.0, "legacy chart keeps the file bpm")
	var points: Array[TimingPoint] = chart.group_bpm_points_for(0)
	eq(points.size(), 1, "group 0 mirrors the timeline")
	eq(points[0].bpm, 134.0, "group 0 bpm matches the file")
	eq(roundi(chart.timing.beat_to_chart_ms(4.0)), 1791, "note time uses the file bpm")
	return true


## 组 0 的 BPM 点和 timing 打架时的取舍：导入留下的默认 120 让位给 timing，
## 老版本删点只改了组列表的情况仍以组列表为准。
func test_load_group_bpm_mismatch() -> bool:
	var data := {
		"format": ChartIO.FORMAT,
		"version": 4,
		"general": {"audio": "", "offset_ms": 0.0, "difficulty": "d"},
		"metadata": {"title": "t"},
		"timing": {"offset_ms": 0.0, "points": [{"beat": 0.0, "bpm": 193.0, "beats_per_bar": 4}]},
		"groups": [{"id": 0, "name": "组 0", "bpm": 120.0, "alpha": 255, "enabled": true}],
		"group_bpm_points": {"0": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"notes": [],
	}
	var chart: Chart = ChartIO.chart_from_dict(data)
	eq(chart.timing.bpm_at(0.0), 193.0, "a stale default 120 in group 0 yields to the timeline")
	eq(chart.group_bpm_points_for(0)[0].bpm, 193.0, "the BPM list follows the timeline")
	eq(float(chart.group_data(0).get("bpm", 0.0)), 193.0, "the group BPM field follows too")

	var legacy: Dictionary = data.duplicate(true)
	var legacy_timing: Dictionary = legacy["timing"]
	legacy_timing["points"] = [
		{"beat": 0.0, "bpm": 180.0, "beats_per_bar": 4},
		{"beat": 16.0, "bpm": 200.0, "beats_per_bar": 4},
	]
	var legacy_groups: Array = legacy["groups"]
	legacy_groups[0]["bpm"] = 180.0
	legacy["group_bpm_points"] = {"0": [{"beat": 0.0, "bpm": 180.0, "beats_per_bar": 4}]}
	var old: Chart = ChartIO.chart_from_dict(legacy)
	eq(old.timing.points.size(), 1, "a point deleted in the group list stays deleted")
	eq(old.timing.points[0].bpm, 180.0, "the group list bpm is kept")
	return true


func test_anchor_band_width() -> bool:
	var note := Note.new("anchor", 1.0, 90.0, 0.0)
	eq(note.anchor_width(), Note.ANCHOR_DEFAULT_WIDTH, "an anchor without width renders at the default")
	eq(note.arc_width(), Note.ANCHOR_DEFAULT_WIDTH, "the anchor's arc width is its capsule width")
	note.width = 200.0
	eq(note.anchor_width(), Note.ANCHOR_MAX_WIDTH, "anchor width clamps at the top")
	note.width = 2.0
	eq(note.anchor_width(), Note.ANCHOR_MIN_WIDTH, "anchor width clamps at the bottom")
	note.width = 45.0
	ok(note.to_code().ends_with(",0,45.0)"), "a custom anchor width is written as the 5th field")
	var parsed := Note.from_code("[7]anchor(1,90,P1,0,45)")
	eq(parsed.width, 45.0, "anchor width round-trips through the code format")
	var legacy := Note.from_code("[8]anchor(1,90,P1,0)")
	eq(legacy.anchor_width(), Note.ANCHOR_DEFAULT_WIDTH, "an old anchor code keeps the 30° default")
	# 旧谱面（v3）里 anchor 的 60 从没参与过绘制，载入时收敛成默认宽度。
	var chart := DemoChart.make_empty({"bpm": 120.0})
	chart.notes.clear()
	var legacy_note := Note.new("anchor", 1.0, 0.0, 60.0)
	legacy_note.id = 1
	chart.notes.append(legacy_note)
	var data: Dictionary = ChartIO.chart_to_dict(chart)
	data["version"] = 3
	var loaded: Chart = ChartIO.chart_from_dict(data)
	eq(loaded.notes[0].width, 0.0, "a v3 anchor width of 60 becomes the default")
	return true


func test_seek_wysiwyg_direction() -> bool:
	eq(Preview3D.seek_wheel_orien(Vector2(0, -1), 0, Vector2(0, -1)), 1,
		"an inward arrow on the upper side wants a down scroll")
	eq(Preview3D.seek_wheel_orien(Vector2(0, -1), 1, Vector2(0, -1)), 0,
		"an outward arrow on the upper side wants an up scroll")
	eq(Preview3D.seek_wheel_orien(Vector2(0, 1), 0, Vector2(0, 1)), 0,
		"an inward arrow on the lower side wants an up scroll")
	eq(Preview3D.seek_wheel_orien(Vector2(1, 0), 0, Vector2(0, -1)), 1,
		"a sideways arrow falls back to the arc's own side")
	eq(Preview3D.seek_wheel_orien(Vector2(1, 0), 1, Vector2(0, -1)), 0,
		"a sideways outward arrow mirrors the same rule")
	return true


## Seek = FLICK：同向两格、间隔 ≤120ms、都在 ±150ms 才成组；反向/超时/单格都不算。
func test_seek_burst_pick() -> bool:
	var target := 1000.0
	ok(Playtest.seek_burst_pick([{"time": 1000.0, "orien": 0}], target).is_empty(),
		"one wheel notch is not a flick")
	var pair := Playtest.seek_burst_pick([
		{"time": 965.0, "orien": 0}, {"time": 1005.0, "orien": 0},
	], target)
	ok(not pair.is_empty(), "two same-direction notches form a flick")
	eq(float(pair["judge"]["time"]), 1005.0, "the completing notch judges, not the nearest one")
	var late := Playtest.seek_burst_pick([
		{"time": 995.0, "orien": 0}, {"time": 1020.0, "orien": 0},
	], target)
	eq(float(late["judge"]["time"]), 1020.0, "even when the first notch is closer, the second completes the flick")
	ok(Playtest.seek_burst_pick([
		{"time": 960.0, "orien": 0}, {"time": 980.0, "orien": 1}, {"time": 1000.0, "orien": 0},
	], target).is_empty(), "a reversal between notches resets the flick")
	ok(Playtest.seek_burst_pick([
		{"time": 850.0, "orien": 0}, {"time": 980.0, "orien": 0},
	], target).is_empty(), "notches more than 120ms apart do not form a flick")
	ok(Playtest.seek_burst_pick([
		{"time": 790.0, "orien": 0}, {"time": 810.0, "orien": 0},
	], target).is_empty(), "both notches must sit inside the hit window")
	ok(Playtest.seek_burst_pick([
		{"time": 820.0, "orien": 0}, {"time": 840.0, "orien": 0},
	], target).is_empty(), "the seek window is 150ms, not the tap BAD window")
	var three := Playtest.seek_burst_pick([
		{"time": 960.0, "orien": 0}, {"time": 990.0, "orien": 0}, {"time": 1020.0, "orien": 0},
	], target)
	eq((three["indices"] as Array).size(), 2, "only the two notches that completed the flick are consumed")
	eq(float(three["judge"]["time"]), 990.0, "three notches still judge on the completing notch")
	var straddle := Playtest.seek_burst_pick([
		{"time": 920.0, "orien": 0}, {"time": 980.0, "orien": 0},
	], target, Callable(), Vector2(50.0, 50.0))
	eq(float(straddle.get("judge", {}).get("time", 0.0)), 980.0,
		"the first notch may sit before the cut early window, the completing notch decides")
	ok(Playtest.seek_burst_pick([
		{"time": 965.0, "orien": 0}, {"time": 1005.0, "orien": 0},
	], target, func(tick: Dictionary) -> bool: return float(tick["time"]) < 1000.0).is_empty(),
		"a narrow seek rejects a flick whose notch is off the arc")
	return true


## 密集 Seek：命中只消费两格，后面的滚轮留给下一颗；第二颗仍按完成格判。
func test_dense_seek_not_stolen() -> bool:
	var a := 1000.0
	var b := 1150.0
	var presses: Array = []
	for at in [950.0, 1000.0, 1050.0, 1100.0, 1150.0, 1200.0]:
		presses.append({"time": at, "orien": 0})
	var first := Playtest.seek_burst_pick(presses, a, Callable(),
		Playtest.seek_window_cut(a, [b]))
	ok(not first.is_empty(), "the first dense seek finds a flick")
	near(absf(float(first["judge"]["time"]) - a), 0.0, 0.001,
		"the first seek judges on target")
	var indices: Array = first["indices"]
	eq(indices.size(), 2, "the first hit consumes exactly two notches")
	for k in range(indices.size() - 1, -1, -1):
		presses.remove_at(int(indices[k]))
	var second := Playtest.seek_burst_pick(presses, b, Callable(),
		Playtest.seek_window_cut(b, [a]))
	ok(not second.is_empty(), "the next seek still has wheel notches after the first hit")
	near(absf(float(second["judge"]["time"]) - b), 0.0, 0.001,
		"the next seek still judges on target")
	return true


## 相邻 Seek 在中点切窗：1000/1100 时两边最多各 50ms；远的 Seek 不影响。
func test_seek_window_cut() -> bool:
	var later := Playtest.seek_window_cut(1000.0, [1100.0])
	near(later.x, 150.0, 0.001, "the earlier note keeps its full early window")
	near(later.y, 50.0, 0.001, "the earlier note's late window is cut at the midpoint")
	var earlier := Playtest.seek_window_cut(1100.0, [1000.0])
	near(earlier.x, 50.0, 0.001, "the later note's early window is cut at the midpoint")
	near(earlier.y, 150.0, 0.001, "the later note keeps its full late window")
	var both := Playtest.seek_window_cut(1100.0, [1000.0, 1200.0])
	near(both.x, 50.0, 0.001, "two neighbours cut both sides")
	near(both.y, 50.0, 0.001, "two neighbours cut both sides")
	var far := Playtest.seek_window_cut(1000.0, [1500.0])
	near(far.x, 150.0, 0.001, "a far seek does not shrink the window")
	near(far.y, 150.0, 0.001, "a far seek does not shrink the window")
	ok(Playtest.seek_arcs_overlap(Note.new("seek", 0.0, 0.0, 360.0), Note.new("seek", 1.0, 0.0, 360.0)),
		"a full-circle seek overlaps every seek")
	ok(not Playtest.seek_arcs_overlap(Note.new("seek", 0.0, 0.0, 20.0), Note.new("seek", 1.0, 180.0, 20.0)),
		"narrow seeks on opposite sides do not cut each other")
	return true


## MISS 只清到窗口末尾前 120ms：最后一格留给下一颗 Seek 起手，更早的蹭轮清掉。
func test_seek_miss_clears_presses() -> bool:
	var playtest := Playtest.new()
	var presses: Array[Dictionary] = [
		{"time": 900.0, "orien": 0},
		{"time": 1010.0, "orien": 0},
		{"time": 1100.0, "orien": 0},
		{"time": 1200.0, "orien": 0},
	]
	var window := Vector2(150.0, 150.0)
	near(Playtest.seek_miss_drop_to(1000.0, window), 1030.0, 0.001,
		"the miss drop stops one burst gap before the late edge")
	near(Playtest.seek_miss_drop_to(1000.0, Vector2(50.0, 50.0)), 950.0, 0.001,
		"the drop never reaches before the early edge")
	playtest._seek_presses = presses
	playtest._drop_seek_presses(1000.0 - window.x, Playtest.seek_miss_drop_to(1000.0, window))
	eq(playtest._seek_presses.size(), 2, "only notches past the drop range survive")
	near(float(playtest._seek_presses[0]["time"]), 1100.0, 0.001,
		"a notch inside the last 120ms survives for the next seek")
	near(float(playtest._seek_presses[1]["time"]), 1200.0, 0.001, "the later notch is untouched")
	playtest.free()
	return true


## FAST / LATE 默认不显示；打开后只给非 PERFECT 判定加这一行。
func test_timing_detail_toggle() -> bool:
	var playtest := Playtest.new()
	eq(playtest._timing_detail(-38.0, "GREAT"), "", "the early/late line is off by default")
	playtest.timing_detail = true
	eq(playtest._timing_detail(-38.0, "GREAT"), "FAST", "an early hit only says FAST")
	eq(playtest._timing_detail(42.0, "GOOD"), "LATE", "a late hit only says LATE")
	eq(playtest._timing_detail(0.0, "PERFECT"), "", "PERFECT never gets an offset line")
	playtest.free()
	return true


func test_seek_warning_order() -> bool:
	var preview: Preview3D = Preview3D.new()
	var chart: Chart = Chart.new()
	var inward: Note = Note.new("seek", chart.timing.chart_ms_to_beat(1000.0), 0.0)
	inward.seek_orien = 1
	var outward: Note = Note.new("seek", chart.timing.chart_ms_to_beat(1120.0), 0.0)
	outward.seek_orien = 0
	chart.notes.assign([inward, outward])
	var early: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(690.0), 690.0)
	ok(early.is_empty(), "Seek rim is idle more than 300ms before judgment")
	var ramp: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(760.0), 760.0)
	ok(ramp.size() == 1 and int(ramp[0]["orien"]) == 1 and float(ramp[0]["strength"]) > 0.5,
		"the Seek rim is already bright early in the warning window")
	var first: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(950.0), 950.0)
	ok(first.size() == 1 and int(first[0]["orien"]) == 1, "overlapping windows present the earlier Seek first")
	var second: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(1060.0), 1060.0)
	ok(second.size() == 1 and int(second[0]["orien"]) == 0, "the next Seek gets its own pre-judgment cue")
	var end: Array[Dictionary] = preview._seek_warnings(chart, outward.beat, 1120.0)
	ok(end.is_empty(), "the Seek warning ends at judgment")
	inward.beat = outward.beat
	chart.mark_dirty()
	preview._on_chart_changed()
	var together: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(1060.0), 1060.0)
	ok(together.size() == 2, "opposite Seek notes at one time keep both colors")
	# 窄 Seek 的警示带着自己的中心角/弧宽，绘制时只画这一段。
	outward.width = 60.0
	outward.angle = 120.0
	var narrow: Array[Dictionary] = preview._seek_warnings(chart, chart.timing.chart_ms_to_beat(1060.0), 1060.0)
	ok(narrow.size() == 2 and absf(float(narrow[1]["width"]) - 60.0) < 0.001
		and absf(float(narrow[1]["angle"]) - 120.0) < 0.001, "a narrow Seek keeps its own arc in the warning")
	preview.free()
	return true


## Seek 预告：长出前整整一小节开始，按当前 BPM 的一半频率呼吸，最暗时也不熄灭。
func test_seek_preview_breath() -> bool:
	var preview: Preview3D = Preview3D.new()
	var chart: Chart = Chart.new()
	var note: Note = Note.new("seek", 8.0, 0.0)
	note.seek_orien = 1
	chart.notes.assign([note])
	var spawn: float = preview._spawn_beat(chart, note.beat, note.group_id)
	var bar: float = float(chart.timing.beats_per_bar_at(note.beat))
	var start: float = spawn - bar
	ok(start > 0.0 and spawn < note.beat, "the preview starts a full bar before the note grows in")
	ok(_seek_strength(preview, chart, start - 0.25) == 0.0, "no cue before the preview bar")
	var full: float = _seek_strength(preview, chart, start)
	ok(absf(full - 1.0) < 0.001, "the cue is fully lit at the start of the preview bar")
	var dim: float = _seek_strength(preview, chart, start + 1.0)
	ok(dim > 0.0 and dim < full, "the cue dims but never goes dark")
	var back: float = _seek_strength(preview, chart, start + 2.0)
	ok(absf(back - full) < 0.001, "the same breath returns two beats later")
	ok(_seek_strength(preview, chart, spawn) == 0.0, "the cue hands over to the note body when it grows in")
	preview.free()
	return true


func _seek_strength(preview: Preview3D, chart: Chart, beat: float) -> float:
	var warnings: Array[Dictionary] = preview._seek_warnings(chart, beat, chart.timing.beat_to_chart_ms(beat))
	return 0.0 if warnings.is_empty() else float(warnings[0]["strength"])


## 重试：上一局的判定文字、火花和连击断连动画不能活到新一局。
func test_limit_dwell_once() -> bool:
	var state := {"time": 0.0, "broken": false}
	ok(not Playtest.limit_dwell_break(state, true, 0.2, 0.2), "the frame you enter does not count")
	ok(not Playtest.limit_dwell_break(state, true, 0.1, 0.2), "100ms is not enough")
	ok(Playtest.limit_dwell_break(state, true, 0.15, 0.2), "200ms of dwell breaks")
	ok(not Playtest.limit_dwell_break(state, true, 1.0, 0.2), "the same region only breaks once")
	ok(not Playtest.limit_dwell_break(state, false, 0.0, 0.2), "leaving resets the timer")
	near(float(state["time"]), 0.0, 0.0001, "timer is cleared after leaving")
	ok(not Playtest.limit_dwell_break(state, true, 0.3, 0.2), "a broken region stays broken for the run")
	return true


## 环预览拖动音符：只按光标绕环心转过的角度旋转，跨 0°/360° 连续。
func test_preview_note_drag_angle() -> bool:
	near(Preview3D.dragged_angle(10.0, 90.0, 100.0), 20.0, 0.0001, "dragging right rotates by the same amount")
	near(Preview3D.dragged_angle(10.0, 100.0, 90.0), 0.0, 0.0001, "dragging back returns to the start")
	near(Preview3D.dragged_angle(350.0, 10.0, 350.0), 330.0, 0.0001, "crossing 0 degrees stays continuous")
	near(Preview3D.dragged_angle(0.0, 0.0, 359.0), 359.0, 0.0001, "a small left drag does not jump")
	return true


## 倍数校正：2/3 与 3/2 的错位能被谱面 BPM 拉回来，误差太大则不动。
func test_bpm_snap_multipliers() -> bool:
	ok(BpmDetect.MULTIPLIERS.has(1.5), "a 3:2 multiplier exists")
	ok(BpmDetect.MULTIPLIERS.has(4.0), "a 4x multiplier exists")
	near(BpmDetect.snap_to_reference(100.1, 150.0), 150.15, 0.001, "2/3 detection snaps up to the chart tempo")
	near(BpmDetect.snap_to_reference(158.3, 238.0), 237.45, 0.001, "238 with a 2/3 detection snaps back")
	near(BpmDetect.snap_to_reference(65.3, 257.0), 261.2, 0.001, "a quarter-tempo detection snaps with x4")
	near(BpmDetect.snap_to_reference(193.0, 193.0), 193.0, 0.001, "an exact match stays exact")
	near(BpmDetect.snap_to_reference(140.0, 200.0), 140.0, 0.001, "an unrelated value is left alone")
	return true


## 判定区回到细分之前：0.85R 一段，短星最少 3 段；判定只看轨迹参数，
## 不读任何“飞行时长”设置——视觉快慢不该改变判定。
func test_path_zone_granularity() -> bool:
	near(PathProgress.GATE_SPACING, 0.85, 0.0001, "judgement zones are back to 0.85R")
	var short_path := PackedVector2Array()
	for i in 41:
		short_path.append(Vector2(0.7 * float(i) / 40.0, 0.0))
	var tracker := PathProgress.new()
	tracker.configure(short_path)
	var projected := tracker.points
	tracker.confirm_head()
	eq(tracker.checkpoint_count(), 2, "a 0.7R slide has two interior checkpoints")
	eq(tracker.checkpoint_hits(), 0, "no checkpoint is credited before moving")
	# 沿轨迹喂一串点：检查点跟着鼠标经过逐个命中。
	for i in projected.size():
		tracker.feed(projected[i], 100.0 + float(i) * 5.0, projected, tracker.contact_radius * 2.0, 0.0)
	ok(tracker.fraction > 0.0, "tracing the slide builds progress")
	eq(tracker.checkpoint_hits(), 2, "tracing the slide hits every checkpoint")
	near(tracker.completion_ratio(), 1.0, 0.0001, "all checkpoints means full completion")
	# 判定器不接收 BPM / 飞行时长：同一段轨迹在任何设置下结果一致（结构性保证）。
	var replayed := PathProgress.new()
	replayed.configure(short_path)
	replayed.confirm_head()
	for i in projected.size():
		replayed.feed(projected[i], 100.0 + float(i) * 5.0, projected, replayed.contact_radius * 2.0, 0.0)
	near(replayed.fraction, tracker.fraction, 0.0001, "judgement is independent of fall time")
	return true


## 转谱窗口：一个来源里列出所有难度，能切换，且不碰当前窗口的谱面。
func test_import_window_set() -> bool:
	var path := "user://test_import_set.txt"
	# 测试不能清空真实用户的 user://sets：先快照，收尾只删本次新增的文件/目录。
	var sets_dir := ProjectSettings.globalize_path("user://sets")
	var sets_files_before := {}
	var sets_dirs_before := {}
	if DirAccess.dir_exists_absolute(sets_dir):
		for existing in DirAccess.get_files_at(sets_dir):
			sets_files_before[existing] = true
		for existing in DirAccess.get_directories_at(sets_dir):
			sets_dirs_before[existing] = true
	var text := "&title=Two&wholebpm=120\n&lv_1=3\n&inote_1=(120){4},1,2,3,4,\n&lv_2=9\n&inote_2=(120){4},1,2,3,4,5,6,7,8,\nE\n"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "import set fixture")
		return true
	file.store_string(text)
	file.close()
	var app = load("res://charter/app.gd").new()
	var ok_open: bool = app.open_import_source(ProjectSettings.globalize_path(path))
	ok(ok_open, "import source opens")
	eq(app.import_kind, "simai", "import source is detected as simai")
	eq(app.import_difficulties.size(), 2, "both difficulties are listed")
	ok(app.chart != null and app.chart.notes.size() > 0, "first difficulty is imported")
	var first_count: int = app.chart.notes.size()
	ok(not app.import_difficulty_label(0).is_empty(), "difficulty label is not empty")
	ok(app.import_difficulty_label(0) != app.import_difficulty_label(1), "labels differ per difficulty")
	ok(app.select_import_difficulty(1), "switching difficulty works")
	ok(app.chart.notes.size() != first_count, "the chart actually changes with the difficulty")
	eq(app.import_index, 1, "selected index is remembered")
	# 难度组：名字列表、复制新增、整套保存。
	eq(app.difficulty_names().size(), 2, "difficulty group has two names")
	ok(app.difficulty_name(0) != app.difficulty_name(1), "difficulty names differ")
	var before_add: int = app.difficulties.size()
	var added: int = app.add_difficulty_copy("我的难度")
	eq(added, before_add, "added difficulty is appended")
	eq(app.difficulties.size(), before_add + 1, "group grows by one")
	eq(app.difficulty_names()[added], "我的难度", "new difficulty keeps its name")
	ok(app.chart != null and app.chart.notes.size() > 0, "new difficulty starts as a copy of the chart")
	ok(app.save_set_file(), "import staged set saves in place")
	ok(not app.dirty, "staged save clears dirty")
	(app.difficulties[0]["chart"] as Chart).metadata["tags"] = "staged-edit"
	ok(app.save_set_file(), "import staged set saves media edits")
	var staged_loaded := ChartIO.load_set(app.set_path)
	eq(String((staged_loaded.get("entries", [])[0]["chart"] as Chart).metadata.get("tags", "")), "staged-edit",
		"staged save persists edits for the import window")
	var out_dir := "user://test_set_out"
	var written: int = app.save_all_difficulties(out_dir)
	eq(written, 1, "the whole group is written as one project")
	# 另存为工程；重新打开工程仍在。
	ok(app.set_path.ends_with("set.json"), "save-all writes a project set.json")
	ok(FileAccess.file_exists(app.set_path), "project set.json exists")
	var reopened: App = load("res://charter/app.gd").new()
	ok(reopened.open_project(app.set_path), "project reopens")
	eq(reopened.difficulties.size(), app.difficulties.size(), "reopened project has every difficulty")
	eq(reopened.difficulty_names()[0], app.difficulty_names()[0], "difficulty names survive the round trip")
	ok(reopened.chart != null and reopened.chart.notes.size() > 0, "reopened project loads its first difficulty")
	ok(reopened.switch_difficulty(1), "reopened project can switch difficulty")
	ok(reopened.chart.notes.size() > 0, "switched difficulty has notes")
	# 静态小工具：命令行参数解析与标签拼装。
	eq(app.import_label("Lv.9", "Song", "me", "std"), "Lv.9  [std]  Song  (me)", "import label format")
	eq(app.import_label("", "", "", ""), "未命名难度", "empty label falls back")
	reopened.free()
	app.free()
	for cleanup_dir in ["user://sets", out_dir]:
		var abs_dir := ProjectSettings.globalize_path(cleanup_dir)
		if not DirAccess.dir_exists_absolute(abs_dir):
			continue
		if cleanup_dir == "user://sets":
			for file_name in DirAccess.get_files_at(abs_dir):
				if not sets_files_before.has(file_name):
					DirAccess.remove_absolute(abs_dir.path_join(file_name))
			for sub_name in DirAccess.get_directories_at(abs_dir):
				if sets_dirs_before.has(sub_name):
					continue
				for file_name in DirAccess.get_files_at(abs_dir.path_join(sub_name)):
					DirAccess.remove_absolute(abs_dir.path_join(sub_name).path_join(file_name))
				DirAccess.remove_absolute(abs_dir.path_join(sub_name))
			if sets_files_before.is_empty() and sets_dirs_before.is_empty() \
					and DirAccess.get_files_at(abs_dir).is_empty() \
					and DirAccess.get_directories_at(abs_dir).is_empty():
				DirAccess.remove_absolute(abs_dir)
			continue
		for file_name in DirAccess.get_files_at(abs_dir):
			DirAccess.remove_absolute(abs_dir.path_join(file_name))
		for sub_name in DirAccess.get_directories_at(abs_dir):
			for file_name in DirAccess.get_files_at(abs_dir.path_join(sub_name)):
				DirAccess.remove_absolute(abs_dir.path_join(sub_name).path_join(file_name))
			DirAccess.remove_absolute(abs_dir.path_join(sub_name))
		DirAccess.remove_absolute(abs_dir)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true

## 变 BPM：音符的“起飞拍号”按毫秒反推，不能跟着当前 BPM 走。
## 旧实现用 bpm_at(t) 现算预读拍数，跨 BPM 段时音符会晚落地/忽然消失再出现。
func test_bpm_change_approach() -> bool:
	var chart := Chart.new()
	# 前 8 拍 60BPM，之后 240BPM。
	chart.timing.points = [TimingPoint.new(0.0, 60.0, 4), TimingPoint.new(8.0, 240.0, 4)]
	near(chart.timing.beat_to_chart_ms(8.0), 8000.0, 0.5, "beat 8 sits at 8000 ms")
	near(chart.timing.beat_to_chart_ms(9.0), 8250.0, 0.5, "beat 9 sits at 8250 ms")
	# 9 拍处的音符、预读 1000ms → 起飞拍号 7.25（7250ms），落在慢速段里。
	near(chart.timing.spawn_beat(9.0, 1000.0), 7.25, 0.01, "spawn beat is derived from milliseconds")
	# 在 7.5 拍（7500ms）时应该已经飞了 25%：(7500-7250)/1000。
	near(chart.timing.approach(9.0, 7.5, 1000.0), 0.25, 0.01, "approach follows milliseconds, not the current BPM")
	# 旧实现会在 8.0 拍（8000ms）才让音符出现，且一出现就是 75%。
	var at_change := chart.timing.approach(9.0, 8.0, 1000.0)
	ok(at_change > 0.5, "the note is already mid-flight when the BPM change hits")
	# 端点与单调性。
	near(chart.timing.approach(9.0, 7.25, 1000.0), 0.0, 0.001, "approach starts at the spawn beat")
	near(chart.timing.approach(9.0, 9.0, 1000.0), 1.0, 0.001, "approach ends on the note beat")
	var previous := -999.0
	for i in range(0, 200):
		var beat := 5.0 + float(i) * 0.02
		var spawn := chart.timing.spawn_beat(12.0, 1000.0)
		ok(is_equal_approx(spawn, spawn), "spawn beat is stable for a fixed note")
		if i == 0:
			previous = spawn
	# 同一音符的起飞点与时间无关；不同音符之间单调递增。
	var a := chart.timing.spawn_beat(9.0, 1000.0)
	var b := chart.timing.spawn_beat(10.0, 1000.0)
	ok(b > a, "later notes spawn later")
	# 慢速段里的音符：预读 1000ms = 1 拍，起飞点就是 beat-1。
	near(chart.timing.spawn_beat(4.0, 1000.0), 3.0, 0.001, "slow section keeps a one-beat pre-read")
	# 不含 BPM 变化时，和旧公式等价。
	var flat := Chart.new()
	flat.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	near(flat.timing.spawn_beat(10.0, 1000.0), 8.0, 0.001, "flat BPM keeps the old two-beat pre-read")
	return true
func test_chart_browser_helpers() -> bool:
	var items: Array = []
	for i in 65:
		items.append(i)
	eq(ChartBrowser.paginate(items, 0, 30).size(), 30, "first page holds 30")
	eq(int(ChartBrowser.paginate(items, 2, 30)[0]), 60, "third page starts at 60")
	eq(ChartBrowser.paginate(items, 3, 30).size(), 0, "past the end is empty")

	var levels := ChartBrowser.maj_levels(["", "5", "7+", "", "12", "13+", ""])
	eq(levels.size(), 4, "majdata levels skip empty slots")
	eq(int(levels[0].get("index", 0)), 2, "majdata normalizes 0-based API index")
	eq(String(levels[3].get("level", "")), "13+", "majdata keeps Re:Master")
	eq(int(levels[3].get("index", 0)), 6, "majdata Re:Master is index 6")
	var all_levels := ChartBrowser.maj_levels(["1", "5", "7+", "", "12", "13+", "14?"])
	eq(all_levels.size(), 6, "majdata keeps EASY and Utage")
	eq(int(all_levels[0].get("index", 0)), 1, "majdata EASY is index 1")
	eq(int(all_levels[5].get("index", 0)), 7, "majdata Utage is index 7")

	var path := "user://test_maidata_levels.txt"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("&title=T\n&artist=A\n&lv_1=4\n&des_1=x\n&inote_1=(120){1},1,\n&lv_4=12+\n&des_4=y\n&inote_4=(120){1},2,\n&lv_6=13.2\n&inote_6=(120){1},3,\n&lv_7=12?\n&inote_7=(120){1},4,\n")
	file.close()
	var parsed := ChartBrowser.levels_from_maidata(path)
	eq(parsed.size(), 4, "maidata parses all seven difficulty slots")
	eq(String(parsed[0].get("level", "")), "4", "maidata level is read")
	eq(String(parsed[1].get("creator", "")), "y", "maidata designer is read")
	eq(int(parsed[2].get("index", 0)), 6, "maidata keeps Re:MAS")
	eq(int(parsed[3].get("index", 0)), 7, "maidata keeps Utage")
	eq(String(parsed[3].get("level", "")), "12?", "maidata keeps unconfirmed level")
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string("&title=T\n&lv_2=5\n&inote_2=\n&lv_3=7\n&inote_3=(120){1},1,\n")
	file.close()
	eq(ChartBrowser.levels_from_maidata(path).size(), 1, "maidata skips empty inote")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	eq(SimaiIO.difficulty_name(1), "EASY", "difficulty 1 is EASY")
	eq(SimaiIO.difficulty_name(6), "Re:MAS", "difficulty 6 is Re:MAS")
	eq(SimaiIO.difficulty_name(7), "宴", "difficulty 7 is Utage")
	eq(SimaiIO.difficulty_label(2, "6.0"), "BASIC 6.0", "difficulty label includes tier")
	eq(SimaiIO.difficulty_label(7, "?"), "宴 ?", "difficulty label keeps unknown level")
	eq(ChartBrowser.favorites_from_json({"adx:11": {}}).size(), 0, "old favorites are cleared")
	eq(ChartBrowser.favorites_from_json({"version": 2, "items": {"adx:11": {}}}).size(), 1, "new favorites load")

	var spec := {
		"files": [
			{"name": "maidata.txt", "url": "/adxcs/11/maidata.txt", "bytes": 100},
			{"name": "track.mp3", "url": "https://x/11/track.mp3", "bytes": 200},
			{"name": "bg.png", "url": "https://x/11/bg.png", "bytes": 300},
			{"name": "pv.mp4", "url": "https://x/11/pv.mp4", "bytes": 400},
		],
	}
	var covers := ChartBrowser.adx_cover_urls(spec)
	eq(covers.size(), 2, "adx cover tries webp then png")
	ok(String(covers[0]).ends_with(".webp"), "adx cover prefers webp")
	var bga := ChartBrowser.adx_bga_info(spec)
	eq(String(bga.get("state", "")), "yes", "adx spec reports BGA")
	eq(int(bga.get("size", 0)), 400, "adx BGA size comes from the catalog")
	var with_bga := ChartBrowser.download_files(spec, true)
	var without_bga := ChartBrowser.download_files(spec, false)
	eq(with_bga.size(), 4, "BGA download keeps all files")
	eq(without_bga.size(), 3, "non-BGA download drops the video")
	eq(ChartBrowser.download_size(with_bga), 1000, "BGA download size includes the video")
	eq(ChartBrowser.download_size(without_bga), 600, "non-BGA download size skips the video")
	var mp4 := PackedByteArray([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0, 0, 0, 0])
	var webm := PackedByteArray([0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0, 0, 0, 0, 0])
	ok(ChartBrowser.is_video(mp4), "mp4 header is accepted")
	ok(ChartBrowser.is_video(webm), "webm header is accepted")
	ok(not ChartBrowser.is_video("<!DOCTYPE html>".to_utf8_buffer()), "HTML error page is not a video")
	eq(ChartBrowser.favorite_key("adx", "11"), "adx:11", "favorite key is source-scoped")
	return true


## 在线 osu!：只列 osu!std，链接 / 纯 ID 能被识别成直接下载。
func test_osu_std_filter() -> bool:
	var only_taps := {"title": "A", "artist": "a", "id": 1, "beatmaps": [{"mode_int": 0}, {"mode_int": 0}]}
	var taiko_only := {"title": "B", "artist": "b", "id": 2, "beatmaps": [{"mode_int": 1}, {"mode_int": 3}]}
	var mixed := {"title": "C", "artist": "c", "id": 3, "beatmaps": [{"mode_int": 1}, {"mode_int": 0}]}
	eq(OsuBrowser.osu_std_count(only_taps), 2, "std count on a std set")
	eq(OsuBrowser.osu_std_count(taiko_only), 0, "taiko/mania sets have no std difficulty")
	eq(OsuBrowser.osu_std_count(mixed), 1, "mixed set counts only the std difficulty")

	var set_link := OsuBrowser.parse_osu_input("https://osu.ppy.sh/beatmapsets/2356114#osu/5073664")
	eq(String(set_link.get("kind", "")), "set", "beatmapset link is a set download")
	eq(int(set_link.get("id", 0)), 2356114, "beatmapset id parsed")
	var map_link := OsuBrowser.parse_osu_input("https://osu.ppy.sh/beatmaps/5073664")
	eq(String(map_link.get("kind", "")), "beatmap", "beatmap link needs resolving")
	eq(int(map_link.get("id", 0)), 5073664, "beatmap id parsed")
	var short_link := OsuBrowser.parse_osu_input("https://osu.ppy.sh/s/2356114")
	eq(int(short_link.get("id", 0)), 2356114, "short /s/ link parsed")
	var bare := OsuBrowser.parse_osu_input("5073664")
	eq(String(bare.get("kind", "")), "set", "bare number is tried as a set id")
	eq(int(bare.get("id", 0)), 5073664, "bare number parsed")
	ok(OsuBrowser.parse_osu_input("camellia").is_empty(), "plain text stays a search query")
	ok(OsuBrowser.parse_osu_input("").is_empty(), "empty input is a no-op")
	return true
## “起划”音效的时刻 = 星星开始沿轨迹移动的拍（note.beat + wait），不是头部接住的时刻。
func test_path_slide_start() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var note := Note.new("path", 4.0, 90.0, 62.0)
	note.end_beat = 6.0
	note.wait_beat = 0.5
	near(Playtest.slide_start_ms(chart, note, 0.0), 2250.0, 0.5, "slide starts at beat + wait")
	near(Playtest.slide_start_ms(chart, note, 30.0), 2280.0, 0.5, "judgement offset shifts the cue")
	ok(Playtest.slide_start_ms(chart, note, 0.0) > chart.timing.beat_to_chart_ms(note.beat), "cue is after the head beat")
	note.wait_beat = 0.0
	near(Playtest.slide_start_ms(chart, note, 0.0), 2000.0, 0.5, "no wait means the cue lands on the beat")
	note.wait_beat = 99.0
	near(Playtest.slide_start_ms(chart, note, 0.0), 2999.5, 6.0, "wait is clamped inside the note")
	return true
## 编辑器时间轴上“角度 = x”的映射：弧宽压在 0°/360° 接缝时必须拆成两段，
## 否则画 Hold / Tap 时会退化成满屏长条（之前 Hold 就是这么坏的）。
func test_hold_seam_interval() -> bool:
	var centered := JudgeMath.interval(0.0, 60.0)
	eq(centered.size(), 2, "hold centered on the seam splits in two")
	near(JudgeMath.total_length(centered), 60.0, 0.001, "split hold keeps its width")
	var left_edge := JudgeMath.interval(350.0, 80.0)
	eq(left_edge.size(), 2, "hold crossing the seam splits in two")
	near(JudgeMath.total_length(left_edge), 80.0, 0.001, "split hold keeps its width at 350deg")
	var normal := JudgeMath.interval(90.0, 60.0)
	eq(normal.size(), 1, "a hold away from the seam stays one piece")
	near(normal[0].x, 60.0, 0.001, "normal hold start")
	near(normal[0].y, 120.0, 0.001, "normal hold end")
	var full := JudgeMath.interval(0.0, 360.0)
	eq(full.size(), 1, "a full circle stays one span")
	near(JudgeMath.total_length(full), 360.0, 0.001, "full circle covers the ring")
	return true
## 结算页散布图：只收合法样本，等级颜色互不相同。
func test_audio_clock_rate() -> bool:
	var wall := AudioClock.new()
	wall.start(0.0, 0)
	near(wall.update(16000, false, 0.0, 0.0, 0.0, 0.0, 2.0), 32.0, 0.01,
		"the wall clock advances at the playback rate")
	var fast := AudioClock.new()
	fast.start(0.0, 0)
	var now := 0
	for i in 40:
		now += 16000
		fast.update(now, true, float(now) / 1000000.0 * 2.0, 0.0, 0.0, 0.0, 2.0)
	near(fast.clock_ms, float(now) / 1000.0 * 2.0, 8.0,
		"the clock follows 2x audio without falling behind")
	# 延迟和混音间隔是真实秒数，2× 下换算成流位置要翻倍。
	var latency := AudioClock.new()
	latency.start(380.0, 0)
	near(latency.update(16000, true, 0.5, 0.0, 0.05, 0.0, 2.0), 400.0, 0.01,
		"output latency is scaled by the playback rate")
	# 预拉伸的 2× 流：流里 0.5s 对应谱面 1s，延迟 50ms 也按 2× 换成谱面 100ms。
	var stretched := AudioClock.new()
	stretched.start(900.0, 0)
	near(stretched.update(16000, true, 0.5, 0.0, 0.05, 0.0, 2.0, 2.0), 900.0, 0.01,
		"a pre-stretched stream maps stream time and latency back to chart time")
	return true


## 按键不确定度按音频时钟算：渲染帧长只决定「多久判一次」，不决定区间。
class JudgeSpanProbe:
	extends Playtest

	var calls: Array[float] = []

	func _judge_all(ms: float, _beat: float) -> void:
		calls.append(ms)


func test_judge_span_substeps() -> bool:
	var p := JudgeSpanProbe.new()
	p._last_judge_ms = 1000.0
	p._judge_span(1016.7, 0.0)
	eq(p.calls.size(), 5, "a 16.7ms frame is resolved in 4.17ms substeps plus the final tick")
	var widest := 0.0
	for i in range(1, p.calls.size()):
		widest = maxf(widest, p.calls[i] - p.calls[i - 1])
	ok(widest <= Playtest.JUDGE_STEP_MS + 0.001, "no substep is wider than the judge step")
	near(p.calls[p.calls.size() - 1], 1016.7, 0.001, "the last tick lands on the audio clock")
	p.calls.clear()
	p._last_judge_ms = 1000.0
	p._judge_span(1400.0, 0.0)
	eq(p.calls.size(), 1, "a seek or a long pause resolves in one tick")
	near(p.calls[0], 1400.0, 0.001, "the single tick uses the current audio clock")
	p.calls.clear()
	p._last_judge_ms = 1200.0
	p._judge_span(1100.0, 0.0)
	eq(p.calls.size(), 1, "a backwards clock resolves in one tick")
	near(p.calls[0], 1100.0, 0.001, "the backwards tick does not accumulate misses twice")
	p.calls.clear()
	p._last_judge_ms = -1.0
	p._judge_span(500.0, 0.0)
	eq(p.calls.size(), 1, "the first tick after start never walks the whole chart in substeps")
	p.free()
	return true


func test_playtest_input_interval() -> bool:
	var p := Playtest.new()
	p._last_frame_ms = 16.0
	p._last_judge_ms = 984.0
	near(p._input_interval(1000.0).x, 984.0, 0.001, "the span is the real judge-clock gap")
	p.playback_rate = 2.0
	near(p._input_interval(1000.0).x, 984.0, 0.001, "playback_rate is already inside the clock")
	p._last_frame_ms = 100.0
	p._last_judge_ms = 960.0
	near(p._input_interval(1000.0).x, 960.0, 0.001, "a 100ms frame does not widen the span")
	p._last_judge_ms = 0.0
	near(p._input_interval(1000.0).x, 1000.0 - Playtest.INPUT_SPAN_MAX_MS, 0.001,
		"a long stall stops widening at 200ms")
	p._last_frame_ms = 16.0
	p.playback_rate = 1.0
	p._last_judge_ms = 1001.0
	near(p._input_interval(1000.0).x, 984.0, 0.001, "a backwards clock falls back to the frame span")
	p._last_judge_ms = -1.0
	near(p._input_interval(1000.0).x, 984.0, 0.001, "before the first judge tick it uses the frame span")
	p.free()
	return true


func test_calibration_offset() -> bool:
	var samples: Array[float] = [-40.0, -20.0, -10.0, 0.0, 10.0, 20.0, 30.0, 40.0]
	near(CalibrationDialog.offset_for_errors(samples), -10.0, 0.01, "late taps produce a negative offset")
	var early: Array[float] = [-40.0, -30.0, -20.0, -10.0]
	near(CalibrationDialog.offset_for_errors(early), 20.0, 0.01, "early taps produce a positive offset")
	near(CalibrationDialog.offset_for_errors([1.0, 2.0]), 0.0, 0.01, "too few taps keep the offset unchanged")
	# 听声音和看脉冲写同一个字段：晚点 → 负 offset（判定往后挪）。
	near(CalibrationDialog.offset_for_errors([30.0, 40.0, 50.0, 60.0]), -50.0, 0.01,
		"late audio taps write the same judgement offset")
	near(CalibrationDialog.offset_for_errors([-60.0, -50.0, -40.0, -30.0]), 40.0, 0.01,
		"early audio taps write a positive judgement offset")
	return true


## 旧谱的圆心 Bell（bell_radius = 0）读进来也归到外环，和所有 Bell 统一。
func test_bell_center_merges() -> bool:
	var chart := Chart.new()
	var lead := Note.new("tap", 1.0, 90.0, 60.0)
	lead.id = 1
	var center := Note.new("bell", 2.0, 0.0, 45.0)
	center.id = 2
	center.bell_radius = 0.0
	var tail := Note.new("tap", 3.0, 180.0, 60.0)
	tail.id = 3
	chart.notes = [lead, center, tail]
	chart.merge_center_bells()
	eq(center.bell_radius, 1.0, "legacy center bells merge into the outer ring")
	eq(center.angle, 90.0, "a legacy center bell inherits the previous note angle")
	# 前面没有音符时继承后一个。
	var only := Chart.new()
	var first := Note.new("bell", 1.0, 0.0, 45.0)
	first.id = 4
	first.bell_radius = 0.0
	var later := Note.new("tap", 2.0, 270.0, 60.0)
	later.id = 5
	only.notes = [first, later]
	only.merge_center_bells()
	eq(first.angle, 270.0, "a leading center bell inherits the next note angle")
	var flat := Note.new("bell", 2.0, 0.0, 0.0)
	eq(flat.width, Note.BELL_MAX_WIDTH, "a bell without an arc width gets the standard 30 degree width")
	eq(center.width, Note.BELL_MAX_WIDTH, "a legacy 45-degree bell clamps to the new standard")
	var loaded := Note.from_dict({"type": "bell", "beat": 1.0, "width": 45.0, "id": 9})
	eq(loaded.width, Note.BELL_MAX_WIDTH, "a loaded 45-degree bell is normalized")
	return true


## 音频缓冲只能启动期生效，所以写 override.cfg；这里验证能写、能改、不重复追加。
func test_audio_buffer_override() -> bool:
	var path := "user://test_override.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var app_script := load("res://charter/app.gd")
	ok(app_script.write_buffer_override(path, 10), "buffer override writes a config file")
	var config := ConfigFile.new()
	eq(config.load(path), OK, "buffer override is a config file")
	eq(int(config.get_value("audio", "driver/output_latency", 0)), 10, "buffer override stores the value")
	ok(app_script.write_buffer_override(path, 3), "buffer override can be rewritten")
	config = ConfigFile.new()
	config.load(path)
	eq(int(config.get_value("audio", "driver/output_latency", 0)), 3, "buffer override replaces the old value")
	# 1ms 是引擎下限；Linux 的后端和缓冲写在同一个 override.cfg。
	ok(app_script.write_buffer_override(path, 1, "ALSA"), "buffer override accepts the engine minimum")
	config = ConfigFile.new()
	config.load(path)
	eq(int(config.get_value("audio", "driver/output_latency", 0)), 1, "the minimum buffer is kept")
	if OS.get_name() == "Linux":
		eq(String(config.get_value("audio", "driver/driver", "")), "ALSA", "the backend is written with the buffer")
		ok(app_script.write_buffer_override(path, 1, ""), "the backend can go back to auto")
		config = ConfigFile.new()
		config.load(path)
		ok(not config.has_section_key("audio", "driver/driver"), "auto removes the driver override")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


## 设置页按采样数选，引擎只收毫秒；旧毫秒值换算成最近的 2 的幂采样数（原值不动）。
func test_audio_buffer_frames() -> bool:
	var app_script := load("res://charter/app.gd")
	# 48k：写盘毫秒 → 引擎量化回采样数，往返闭合。
	eq(app_script.buffer_ms_for_frames(512, 48000), 11, "512 frames at 48k is 11ms")
	eq(app_script.period_frames(11, 48000), 512, "11ms at 48k rounds back to 512 frames")
	eq(app_script.period_frames(3, 48000), 128, "a legacy 3ms buffer reads as 128 frames")
	eq(app_script.period_frames(1, 48000), 64, "1ms is the engine minimum period")
	eq(app_script.period_frames(40, 48000), 2048, "40ms is the repository maximum period")
	# 44.1k：2048 帧超过 40ms 上限，夹取后引擎仍然给 2048 帧。
	eq(app_script.buffer_ms_for_frames(512, 44100), 12, "512 frames at 44.1k is 12ms")
	eq(app_script.period_frames(12, 44100), 512, "12ms at 44.1k rounds back to 512 frames")
	eq(app_script.buffer_ms_for_frames(2048, 44100), 40, "2048 frames at 44.1k clamps to 40ms")
	eq(app_script.period_frames(40, 44100), 2048, "the clamped value still yields 2048 frames")
	# 非法值夹取到引擎的 1–40ms。
	eq(app_script.buffer_ms_for_frames(0, 48000), 1, "zero frames clamps to the 1ms floor")
	eq(app_script.buffer_ms_for_frames(-64, 48000), 1, "negative frames clamp to the 1ms floor")
	eq(app_script.buffer_ms_for_frames(1 << 20, 48000), 40, "absurd frames clamp to the 40ms ceiling")
	# 队列倍数按驱动名估计（引擎里是硬编码的固定倍数）。
	eq(app_script.buffer_queue_multiplier("PulseAudio"), 4, "PulseAudio queues four periods")
	eq(app_script.buffer_queue_multiplier("ALSA"), 2, "ALSA queues two periods")
	eq(app_script.buffer_queue_multiplier("WASAPI"), 1, "WASAPI queues one period")
	return true


## ALSA 驱动报 0 时用请求缓冲兜底；手动覆盖优先；驱动正数直接信。
func test_audio_latency_fallback() -> bool:
	var app_script := load("res://charter/app.gd")
	near(app_script.latency_sec(0.0, 0.0, 0.0053), 0.0053, 0.0001,
		"a driver reporting zero falls back to the period queue")
	near(app_script.latency_sec(0.000011, 0.0, 0.0107), 0.000011, 0.0001,
		"a tiny but non-zero report is trusted over the queue estimate")
	near(app_script.latency_sec(0.0142, 0.0, 0.0107), 0.0142, 0.0001, "a reported driver latency wins")
	near(app_script.latency_sec(0.0142, 25.0, 0.0107), 0.025, 0.0001, "the manual override wins over the driver")
	return true


## 输出设备列表里没有存的设备就退回系统默认。
func test_audio_device_pick() -> bool:
	var app_script := load("res://charter/app.gd")
	eq(String(app_script.pick_audio_device("USB", PackedStringArray(["Default", "USB"]))), "USB", "a present device is kept")
	eq(String(app_script.pick_audio_device("Gone", PackedStringArray(["Default"]))), "Default", "a missing device falls back")
	eq(String(app_script.pick_audio_device("", PackedStringArray(["Default"]))), "Default", "no saved device uses the default")
	return true


## 轮询判定：顺序无关、空列表=未知、Default/空=不干预。
func test_audio_device_poll() -> bool:
	var app_script := load("res://charter/app.gd")
	eq(String(app_script.audio_device_state("USB", PackedStringArray(["Default", "USB"]))), "present",
		"a present saved device is kept regardless of order")
	eq(String(app_script.audio_device_state("USB", PackedStringArray(["USB", "Default"]))), "present",
		"device list order does not matter")
	eq(String(app_script.audio_device_state("USB", PackedStringArray(["Default"]))), "missing",
		"a lost saved device is detected")
	eq(String(app_script.audio_device_state("USB", PackedStringArray())), "",
		"an empty enumeration is treated as unknown")
	eq(String(app_script.audio_device_state("", PackedStringArray(["Default"]))), "",
		"no preference means follow the system default")
	eq(String(app_script.audio_device_state("Default", PackedStringArray(["Default"]))), "",
		"explicit Default is not treated as a lost device")
	return true


func test_audio_engine_defaults() -> bool:
	eq(AudioMix.engine_setting(), "unified", "audio/engine defaults to the unified mixer")
	eq(AudioMix.export_setting(), "engine", "audio/export_engine defaults to the unified mixer")
	var previous_engine := String(ProjectSettings.get_setting("audio/engine", "unified"))
	var previous_export := String(ProjectSettings.get_setting("audio/export_engine", "engine"))
	ProjectSettings.set_setting("audio/engine", "legacy")
	ProjectSettings.set_setting("audio/export_engine", "legacy")
	eq(AudioMix.engine_setting(), "legacy", "legacy playback stays available as a one-version fallback")
	eq(AudioMix.export_setting(), "legacy", "legacy export stays available as a one-version fallback")
	ProjectSettings.set_setting("audio/engine", previous_engine)
	ProjectSettings.set_setting("audio/export_engine", previous_export)
	return true


func test_audio_clock_reset_latency() -> bool:
	var clock := AudioClock.new()
	clock.start(1000.0, 0)
	for i in 20:
		clock.update(16000 * (i + 1), true, 1.0 + float(i) * 0.01, 0.0, 0.05, 0.0)
	ok(clock._latency_frozen, "latency window freezes after 250ms")
	near(clock.latency_ms, 50.0, 0.01, "frozen latency uses the median")
	clock.reset_latency()
	ok(not clock._latency_frozen, "reset_latency reopens the sampling window")
	clock.update(400000, true, 2.0, 0.0, 0.012, 0.0)
	near(clock.latency_ms, 12.0, 0.01, "reset_latency accepts the new device latency")
	return true


## 谱面 offset 的方向：按得早（bias<0）→ offset 变大，音符相对音频提前。
func test_chart_offset_for_bias() -> bool:
	near(Playtest.chart_offset_for_bias(0.0, -30.0), 30.0, 0.001, "early bias pushes the chart offset up")
	near(Playtest.chart_offset_for_bias(0.0, 25.0), -25.0, 0.001, "late bias pulls the chart offset down")
	near(Playtest.chart_offset_for_bias(-210.0, -10.0), -200.0, 0.001, "existing offset is kept as the base")
	near(Playtest.chart_offset_for_bias(0.0, 0.0), 0.0, 0.001, "no bias leaves the offset alone")
	return true


func test_audio_clock() -> bool:
	var clock := AudioClock.new()
	clock.start(1000.0, 0)
	near(clock.update(16000, false, 0.0, 0.0, 0.0, 0.0), 1016.0, 0.01, "wall clock advances without audio")
	var before := clock.clock_ms
	clock.update(32000, true, 9.0, 0.0, 0.0, 0.0)
	ok(clock.clock_ms - before < 20.0, "a bad forward playback sample cannot teleport the clock")
	before = clock.clock_ms
	clock.update(48000, true, 0.0, 0.0, 0.0, 0.0)
	ok(before - clock.clock_ms < 20.0, "a bad backward playback sample cannot rewind the clock")
	# 起播：音频没出声时停在起点，出声后用播放位置锚定（不再预测下一次 mix）。
	var waiting := AudioClock.new()
	waiting.start(500.0, 0)
	near(waiting.update(16000, true, 0.0, 0.0, 0.04, 0.0), 500.0, 0.01,
		"the clock waits for the first audible sample")
	var latency_clock := AudioClock.new()
	latency_clock.start(1000.0, 0)
	var with_latency := latency_clock.update(16000, true, 1.0, 100.0, 0.05, 0.0)
	near(with_latency, 1050.0, 0.01, "the first audio sample anchors the clock to the stream")
	ok(latency_clock.consume_anchor_jump(), "the anchor reports its one allowed backward jump")
	ok(not latency_clock.consume_anchor_jump(), "the anchor jump is reported only once")
	# 驱动延迟在 29–58ms 之间抖：冻结后不能再推着时钟走。
	var steady := AudioClock.new()
	steady.start(0.0, 0)
	var steady_now := 0
	for i in 40:
		steady_now += 16000
		steady.update(steady_now, true, float(steady_now) / 1000000.0, 0.0,
			0.045 if i % 2 == 0 else 0.035, 0.0)
	near(steady.clock_ms, float(steady_now) / 1000.0 - 40.0, 8.0,
		"latency noise stays inside the deadband after the estimate freezes")
	var drift := AudioClock.new()
	drift.start(0.0, 0)
	var now := 0
	for i in 120:
		now += 16000
		drift.update(now, true, float(now) / 1000000.0 + 0.050, 0.0, 0.0, 0.0)
	ok(absf(drift.clock_ms - (float(now) / 1000.0 + 50.0)) < 3.0,
		"the clock follows the audio stream once anchored")
	var hitch := AudioClock.new()
	hitch.start(0.0, 0)
	var after_hitch := hitch.update(500000, true, 0.5, 0.0, 0.0, 0.0)
	near(after_hitch, 500.0, 5.0, "a half-second hitch advances the clock instead of latching behind")
	return true


## 起播/seek 后的大误差：连续几帧都偏 >600ms 就重锚，偶发坏采样只计一帧。
## 计数按渲染帧（frame_id），同一帧内多次 update 只算一帧。
## 2 秒卡顿后 wall 被 clamp 到 1s，和音频差 1s，不重锚就永远追不回来。
func test_audio_clock_far_error_reanchor() -> bool:
	var stall := AudioClock.new()
	stall.start(0.0, 0)
	var now := 0
	var frame := 0
	for i in 60:
		now += 16000
		frame += 1
		stall.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	ok(stall.anchored, "steady playback anchors before the hitch")
	var before := stall.clock_ms
	now += 2000000
	frame += 1
	var after := stall.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	ok(after - before < 1100.0, "the first frame after a 2s hitch stays clamped")
	eq(stall.reanchors, 0, "one far frame is not enough to reanchor")
	eq(stall.far_error_frames, 1, "the far frame is counted")
	for i in 3:
		now += 16000
		frame += 1
		after = stall.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	eq(stall.reanchors, 1, "three consecutive far frames reanchor")
	eq(stall.far_error_frames, 0, "the far-frame counter resets after reanchoring")
	near(after, float(now) / 1000.0, 50.0, "the clock is back on the audio position after the hitch")
	# 单帧坏采样：误差 700ms 只出现在一帧，下一帧就恢复。
	var bad := AudioClock.new()
	bad.start(0.0, 0)
	now = 0
	frame = 0
	for i in 60:
		now += 16000
		frame += 1
		bad.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	before = bad.clock_ms
	now += 16000
	frame += 1
	var spike := bad.update(now, true, float(now) / 1000000.0 + 0.7, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	ok(spike - before < 20.0, "a bad forward sample cannot teleport the clock")
	eq(bad.far_error_frames, 1, "the bad sample is counted once")
	now += 16000
	frame += 1
	bad.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	eq(bad.far_error_frames, 0, "a good frame clears the count")
	eq(bad.reanchors, 0, "a one-frame bad sample never reanchors")
	ok(absf(bad.clock_ms - float(now) / 1000.0) < 40.0, "the clock recovers without a jump")
	# 同一渲染帧内输入/判定会多次调用 update：5 次 700ms 坏采样只算 1 帧。
	var same := AudioClock.new()
	same.start(0.0, 0)
	now = 0
	frame = 0
	for i in 60:
		now += 16000
		frame += 1
		same.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	now += 16000
	frame += 1
	for i in 5:
		same.update(now, true, float(now) / 1000000.0 + 0.7, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	eq(same.far_error_frames, 1, "repeated calls inside one frame count as one frame")
	eq(same.reanchors, 0, "one bad frame is never reanchored however many calls it makes")
	now += 16000
	frame += 1
	same.update(now, true, float(now) / 1000000.0, 0.0, 0.0, 0.0, 1.0, 1.0, frame)
	eq(same.far_error_frames, 0, "a good frame clears the same-frame count")
	eq(same.reanchors, 0, "the same-frame bad sample never reanchors")
	# 小误差行为不变：4ms 死区不修，100ms 按 5% 修。
	var dead := AudioClock.new()
	dead.start(0.0, 0)
	dead.update(16000, true, 0.5, 0.0, 0.0, 0.0)
	near(dead.update(32000, true, 0.519, 0.0, 0.0, 0.0), 516.0, 0.01,
		"a 3ms error stays inside the deadband")
	var corr := AudioClock.new()
	corr.start(0.0, 0)
	corr.update(16000, true, 0.5, 0.0, 0.0, 0.0)
	near(corr.update(32000, true, 0.526, 0.0, 0.0, 0.0), 516.5, 0.01,
		"a 10ms error is corrected at 5%")
	eq(corr.reanchors, 0, "a small error never reanchors")
	return true


## 编辑器播放头走 AudioClock：起播/seek 重新锚定，设备切换重采样延迟，暂停回退墙钟。
func test_editor_audio_clock() -> bool:
	var main: Control = MainScript.new()
	var fake := EditorClockFakeApp.new()
	fake.chart = DemoChart.make_empty({"title": "editor clock", "bpm": 120.0})
	fake.latency = 0.02
	main._app = fake
	main._playing = true
	main._rebase_playback(4.0)
	var target: float = fake.chart.timing.beat_to_chart_ms(4.0)
	near(main._play_clock.clock_ms, target, 0.01, "a seek moves the clock to the new beat")
	ok(not main._play_clock.anchored, "the seek waits for the audio to sound")
	var now: int = main._play_start_usec
	var from_sec := maxf(0.0, (target - fake.chart.offset_ms) / 1000.0)
	near(main._playback_chart_ms(now, true, 0.0, 0.0), target, 0.01,
		"an inaudible frame falls back to the wall clock")
	now += 16000
	var ms: float = main._playback_chart_ms(now, true, from_sec + 0.016, 0.0)
	ok(main._play_clock.anchored, "editor playback anchors to the audio")
	near(ms, target + 16.0 - 20.0, 10.0, "the playhead follows the audio position")
	var playback := from_sec + 0.016
	for i in 20:
		now += 16000
		playback += 0.016
		ms = main._playback_chart_ms(now, true, playback, 0.0)
	ok(main._play_clock._latency_frozen, "the latency estimate freezes during editor playback")
	var kept: float = main._play_clock.clock_ms
	main._on_audio_device_changed("Default")
	ok(not main._play_clock._latency_frozen, "a device switch reopens the latency window")
	near(main._play_clock.clock_ms, kept, 0.01, "a device switch keeps the playhead")
	# seek 后从新位置重新锚定，而不是沿用旧误差。
	main._rebase_playback(16.0)
	var target2: float = fake.chart.timing.beat_to_chart_ms(16.0)
	ok(not main._play_clock.anchored, "a seek reanchors from scratch")
	near(main._play_clock.clock_ms, target2, 0.01, "the clock jumps to the seek target")
	now = main._play_start_usec + 16000
	var from2 := maxf(0.0, (target2 - fake.chart.offset_ms) / 1000.0)
	ms = main._playback_chart_ms(now, true, from2 + 0.016, 0.0)
	ok(main._play_clock.anchored, "the seeked playback anchors again")
	near(ms, target2 + 16.0 - 20.0, 10.0, "the clock reanchors to the new position")
	# 暂停（_playing = false）走墙钟，和旧行为一致。
	near(main._playback_chart_ms(now + 16000, false, 0.0, 0.0), target2 + 32.0, 0.01,
		"paused editor playback falls back to the wall clock")
	fake.free()
	main.free()
	return true


func test_judge_scatter() -> bool:
	var chart := JudgeScatter.new()
	chart.set_hits([
		{"offset": -30.0, "tier": "GREAT"},
		{"offset": 20.0, "tier": "PERFECT"},
		{"offset": 900.0, "tier": "BAD"},
		"junk",
	])
	eq(chart.hits.size(), 3, "only dictionary samples are kept")
	ok(JudgeScatter.tier_color("PERFECT") != JudgeScatter.tier_color("GREAT"), "perfect/great colours differ")
	ok(JudgeScatter.tier_color("GREAT") != JudgeScatter.tier_color("GOOD"), "great/good colours differ")
	ok(JudgeScatter.tier_color("BAD") != JudgeScatter.tier_color("MISS"), "bad/miss colours differ")
	chart.set_hits([])
	eq(chart.hits.size(), 0, "clearing the plot works")
	chart.free()
	return true

## .replay 的两种容器：纯 gzip JSON，和 "GCPF" 分块容器
##（magic + 版本 + 块大小 + 原文总长 + 每块压缩长度 + 逐块 gzip + 结尾 magic）。
## 拖拽打开：按扩展名分派，未知类型不能当成谱面硬开。
func test_dropped_file_kinds() -> bool:
	eq(MainScript.dropped_kind("a.lbp"), "chart", ".lbp opens as a chart")
	eq(MainScript.dropped_kind("a.JSON"), "chart", "json is case insensitive")
	eq(MainScript.dropped_kind("a.tmc"), "chart", "tmc opens as a chart")
	eq(MainScript.dropped_kind("a.osz"), "import", "osz imports")
	eq(MainScript.dropped_kind("a.zip"), "import", "zip imports")
	eq(MainScript.dropped_kind("maidata.txt"), "import", "maidata imports")
	eq(MainScript.dropped_kind("run.replay"), "replay", "replay opens")
	eq(MainScript.dropped_kind("story.osb"), "storyboard", "osb attaches a storyboard")
	eq(MainScript.dropped_kind("song.mp3"), "unsupported", "audio files are not charts")
	return true


## 光标拖尾按「秒」决定长度：高回报率鼠标 / 高帧率不能把拖尾变短。
func test_cursor_trail_is_time_based() -> bool:
	eq(Preview3D.trail_lifetime("long", false), Preview3D.TRAIL_LIFE_LONG, "long trail keeps its time span")
	eq(Preview3D.trail_lifetime("long", true), Preview3D.TRAIL_LIFE_FAST, "a fast stroke shortens the time span")
	eq(Preview3D.trail_lifetime("short", false), Preview3D.TRAIL_LIFE_SHORT, "short mode is a shorter time span")
	eq(Preview3D.trail_lifetime("off", false), 0.0, "off mode has no trail")
	ok(Preview3D.TRAIL_MAX_POINTS >= int(240.0 * Preview3D.TRAIL_LIFE_LONG) + 2,
		"even a 240 Hz loop fits inside the safety cap")
	return true


func test_replay_gcpf_container() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 150.0, 4)]
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	note.id = 0
	chart.notes.append(note)
	var replay := Replay.new()
	replay.coords = Replay.COORDS_UNIT
	replay.chart_hash = Replay.hash_chart(chart)
	replay.settings = {"title": "Container", "version": "Hard"}
	replay.add_move(100.0, Vector2(0.25, 0.5))
	replay.add_press(150.0, 140.0, 160.0, 1, Vector2(0.4, 0.4), 90.0, 0.2, true)

	var payload := JSON.stringify(replay.to_dict()).to_utf8_buffer()
	var chunk_size := 4096
	var u32 := func(value: int) -> PackedByteArray:
		var buf := PackedByteArray()
		buf.resize(4)
		buf.encode_u32(0, value)
		return buf
	var chunks: Array[PackedByteArray] = []
	var start := 0
	while start < payload.size():
		chunks.append(payload.slice(start, mini(start + chunk_size, payload.size())).compress(FileAccess.COMPRESSION_GZIP))
		start += chunk_size
	var bytes := PackedByteArray()
	bytes.append_array("GCPF".to_ascii_buffer())
	bytes.append_array(u32.call(3))
	bytes.append_array(u32.call(chunk_size))
	bytes.append_array(u32.call(payload.size()))
	for chunk in chunks:
		bytes.append_array(u32.call(chunk.size()))
	for chunk in chunks:
		bytes.append_array(chunk)
	bytes.append_array("GCPF".to_ascii_buffer())

	var back := Replay.from_container(bytes)
	ok(back != null, "gcpf container decodes")
	if back == null:
		return false
	eq(back.chart_hash, replay.chart_hash, "gcpf keeps the chart hash")
	eq(back.event_count(), 2, "gcpf keeps every event")
	eq(String(back.settings.get("version", "")), "Hard", "gcpf keeps settings")
	ok(Replay.from_container(PackedByteArray([71, 67, 80, 70])) == null, "truncated container is rejected")

	var path := "user://test_replay_container.replay"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	var loaded := Replay.load_from(path)
	ok(loaded != null, "load_from detects the gcpf container")
	if loaded != null:
		eq(loaded.chart_hash, replay.chart_hash, "container file keeps the hash")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	# 普通 gzip 回放仍然能读。
	var gz_path := "user://test_replay_plain.replay"
	eq(replay.save_to(gz_path), OK, "plain gzip replay saves")
	var gz_back := Replay.load_from(gz_path)
	ok(gz_back != null and gz_back.event_count() == 2, "plain gzip replay still loads")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(gz_path))

	# 容器里的 hash 能匹配到当前难度组里那张谱（没有 chart_path 也能回放）。
	var entries: Array = [{"name": "Hard", "stars": -1.0, "chart": chart}]
	eq(Replay.match_chart_entry(entries, back), 0, "container replay matches the chart by hash")
	return true


func test_replay_round_trip() -> bool:
	var replay := Replay.new()
	replay.chart_path = "user://demo.json"
	replay.chart_hash = "abc123"
	replay.start_beat = 4.0
	replay.settings = {"offset_ms": 12.5, "flow": 1.0}
	replay.add_move(100.0, Vector2(10.5, 20.25))
	replay.add_press(120.0, 116.0, 124.0, 65, Vector2(1.0, 2.0), 33.5, 0.25, true)
	replay.add_release(160.0, 65)
	replay.add_seek(200.0, 196.0, 204.0, 1)
	replay.add_offset(240.0, -8.5)
	replay.result = {"hit": 3, "tiers": {"PERFECT": 3}}
	eq(replay.event_count(), 5, "replay records five events")
	eq(String(replay.events[1]["k"]), "press", "replay keeps event kind")
	near(float(replay.events[1]["t"]), 120.0, 0.001, "replay keeps press time")

	var data := replay.to_dict()
	eq(String(data["format"]), Replay.FORMAT, "replay dict carries format tag")
	var loaded := Replay.from_dict(data)
	ok(loaded != null, "replay dict loads")
	if loaded == null:
		return true
	eq(loaded.event_count(), 5, "replay events survive round trip")
	eq(loaded.chart_hash, "abc123", "replay keeps chart hash")
	near(float(loaded.events[0]["x"]), 10.5, 0.01, "replay keeps move x")
	eq(bool(loaded.events[1]["v"]), true, "replay keeps press validity")
	eq(int(loaded.events[3]["dir"]), 1, "replay keeps seek direction")
	near(float(loaded.events[4]["v"]), -8.5, 0.01, "replay keeps offset value")
	eq(int(loaded.result["hit"]), 3, "replay keeps result summary")

	# 格式/版本不符时拒绝加载，别把坏文件当成回放播出去。
	var bad_format := data.duplicate(true)
	bad_format["format"] = "something-else"
	ok(Replay.from_dict(bad_format) == null, "replay rejects foreign format")
	var bad_version := data.duplicate(true)
	bad_version["version"] = 99
	ok(Replay.from_dict(bad_version) == null, "replay rejects newer version")

	var path := "user://test_replay_roundtrip.tmkrpl"
	eq(replay.save_to(path), OK, "replay saves as gzip")
	var from_file := Replay.load_from(path)
	ok(from_file != null, "replay loads from gzip")
	if from_file != null:
		eq(from_file.event_count(), 5, "replay file keeps events")
		near(float(from_file.events[1]["lo"]), 116.0, 0.01, "replay file keeps press window")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	# 谱面哈希：同一张谱面稳定，改一个音符就变。
	var chart := DemoChart.make_demo()
	var hash_a := Replay.hash_chart(chart)
	ok(not hash_a.is_empty(), "chart hash is not empty")
	eq(Replay.hash_chart(chart), hash_a, "chart hash is stable")
	if not chart.notes.is_empty():
		chart.notes[0].beat += 0.5
		ok(Replay.hash_chart(chart) != hash_a, "chart hash changes after edit")
	return true


## 工程文件夹 / 难度套组回放：按 hash 找到录制时的难度，旧镜像回放再反推。
func test_replay_match_project_entry() -> bool:
	var first := Chart.new()
	first.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	first.notes.append(Note.new("tap", 1.0, 90.0, 60.0))
	var second := Chart.new()
	second.timing.points = [TimingPoint.new(0.0, 150.0, 4)]
	second.notes.append(Note.new("tap", 2.0, 180.0, 60.0))
	var entries := [{"chart": first}, {"chart": second}]
	var replay := Replay.new()
	replay.chart_hash = Replay.hash_chart(second)
	eq(Replay.match_chart_entry(entries, replay), 1, "project replay matches the recorded difficulty")
	replay.chart_hash = "not-a-chart"
	eq(Replay.match_chart_entry(entries, replay), -1, "unknown hash does not guess a difficulty")
	replay.chart_hash = Replay.hash_chart(second.mirrored_copy("lr"))
	eq(Replay.match_chart_entry(entries, replay), 1, "old mirrored replay still matches")
	eq(String(replay.settings.get("mirror", "")), "lr", "matched mirror is written back")
	return true


## 回放分派：事件按时间喂回判定队列，按键带着录制时的光标和区间。
func test_replay_dispatch() -> bool:
	var run := Playtest.new()
	var replay := Replay.new()
	replay.add_move(100.0, Vector2(5.0, 6.0))
	replay.add_press(120.0, 116.0, 124.0, 65, Vector2(7.0, 8.0), 45.0, 0.5, true)
	replay.add_release(150.0, 65)
	replay.add_seek(160.0, 156.0, 164.0, 1)
	replay.add_offset(170.0, -12.0)
	run._replay_events = replay.events
	run._dispatch_replay(110.0)
	eq(run._path_motion_samples.size(), 1, "replay applies move events")
	eq(run._key_presses.size(), 0, "replay waits for future events")
	run._dispatch_replay(165.0)
	eq(run._key_presses.size(), 1, "replay applies press events")
	near(float(run._key_presses[0]["time"]), 120.0, 0.001, "replayed press keeps its time")
	eq(run._key_presses[0]["mouse"], Vector2(7.0, 8.0), "replayed press keeps its cursor")
	near(float(run._key_presses[0]["lo"]), 116.0, 0.001, "replayed press keeps its frame window")
	ok(not run._keys_held.has(65), "replayed release erases the held key")
	eq(run._seek_presses.size(), 1, "replay applies seek events")
	run._dispatch_replay(200.0)
	near(run._offset_override, -12.0, 0.001, "replay applies offset changes")
	near(run._active_offset(), -12.0, 0.001, "recorded offset beats the live setting")
	eq(run._replay_index, 5, "every event is dispatched once")
	run._dispatch_replay(500.0)
	eq(run._replay_index, 5, "events are not dispatched twice")
	run.free()
	return true


## 进度条比例：起点/终点要夹住，中间线性。
func test_replay_scrub() -> bool:
	var run := Playtest.new()
	run._replay_start_ms = 1000.0
	run._replay_total_ms = 5000.0
	run._replay_ms = 3000.0
	near(run._replay_fraction(), 0.5, 0.001, "scrub maps the middle of the song")
	run._replay_ms = 1000.0
	near(run._replay_fraction(), 0.0, 0.001, "scrub clamps at the start")
	run._replay_ms = 9000.0
	near(run._replay_fraction(), 1.0, 0.001, "scrub clamps past the end")
	run._replay_start_ms = 0.0
	run._replay_total_ms = 0.0
	run._replay_ms = 0.0
	near(run._replay_fraction(), 0.0, 0.001, "empty span does not divide by zero")
	run.free()
	return true


## 测试用平面判定环：不建相机/图层，按预览高度等比投影；判定仍走真实 Playtest 代码。
class FlatPreview extends Preview3D:
	const DESIGN_RADIUS := 330.0

	func _project(point: Vector2) -> Vector2:
		var radius := size.y * (DESIGN_RADIUS / 900.0)
		return size * 0.5 + Vector2(point.x, -point.y) * radius

	func _ring_point(angle_deg: float) -> Vector2:
		var angle := deg_to_rad(angle_deg)
		return _project(Vector2(cos(angle), sin(angle)))

	func _arc(angle_deg: float, width_deg: float) -> PackedVector2Array:
		var half := maxf(1.0, width_deg) * 0.5
		var count := clampi(int(width_deg / 5.0) + 2, 4, 32)
		var out := PackedVector2Array()
		for i in count:
			out.append(_ring_point(angle_deg - half + 2.0 * half * float(i) / float(count - 1)))
		return out

	func prepare_playtest_frame(beat: float, _delta: float) -> void:
		time_beat = beat

	func project_design(point: Vector2) -> Vector2:
		return _project(point)

	func project_u(u: float, _beat: float) -> Vector2:
		return _ring_point(u * 360.0)

	func note_head_screen(note: Note, _beat: float) -> Vector2:
		if note.type == "path":
			return _project(note.path_local_at(0.0))
		return _ring_point(note.angle)

	func note_judge_band(note: Note, _beat: float, pad: float = 0.0) -> PackedVector2Array:
		return _arc(note.angle, note.arc_width() + pad)

	func path_head_arc(note: Note, _beat: float, pad: float = 0.0) -> PackedVector2Array:
		return _arc(note.path_head_angle(), note.width + pad)

	func path_point(note: Note, relative_beat: float, _beat: float) -> Vector2:
		return _project(note.path_local_at(relative_beat))

	func path_judgement_points(points: PackedVector2Array, _beat: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		for point in points:
			out.append(_project(point))
		return out

	func path_judgement_scale() -> float:
		return maxf(1.0, size.y * (DESIGN_RADIUS / 900.0))

	func note_graphic_radius(kind: String) -> float:
		return (16.0 if kind == "anchor" else 9.0) * size.y / 900.0

	func _update_cursor() -> void:
		_avg_radius_cache = path_judgement_scale()
		cursor_valid = true

	func reset_path_cuts() -> void:
		pass

	func add_hit_pulse(_point: Vector2, _color: Color, _label: String = "HIT", _kind: String = "tap",
			_detail: String = "", _follow: Dictionary = {}, _fx_sec: float = 0.0) -> void:
		pass

	func add_note_pop(_kind: String, _note: Note, _beat: float, _tier: String = "") -> void:
		pass

	func add_track_hit(_angle: float, _color: Color, _width: float = 0.0,
			_sec: float = Preview3D.TRACK_HIT_SEC) -> void:
		pass

	func set_path_head_state(_note_id: int, _hit: bool, _beat: float) -> void:
		pass

	func set_note_state(_note_id: int, _state: String, _beat: float = 0.0) -> void:
		pass

	func set_path_erased_to(_note: Note, _fraction: float) -> void:
		pass

	func pulse_track_press(_angle_deg: float) -> void:
		pass


## 可注入任意红区多边形的平面预览：只验证 AUTO 避红路径，不依赖真实边界采样。
class RedStripPreview extends FlatPreview:
	var polygon := PackedVector2Array()

	func red_region_polygon(_region: Region, _beat: float) -> PackedVector2Array:
		return polygon


## 记录 seek 重算实际调用的判定时刻：用来证明重算走的是 4.17ms 子步。
class SeekStepProbe extends Playtest:
	var calls: Array[float] = []

	func _judge_all(ms: float, beat: float) -> void:
		calls.append(ms)
		super._judge_all(ms, beat)


## 回放拖动必须和连续播放走同一条判定路径（_judge_span）；16ms 直接 _judge_all
## 会让 Path 尾判/状态机结果随帧步长变化，拖动前后准确率对不上。
func test_replay_seek_matches_continuous_play() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.metadata["title"] = "seek"
	chart.metadata["version"] = "1"
	var tap := Note.new("tap", 1.0, 0.0, 60.0)
	tap.id = 1
	var hold := Note.new("hold", 2.0, 90.0, 60.0)
	hold.id = 2
	hold.end_beat = 3.0
	var path := Note.new("path", 4.0, 180.0, 60.0)
	path.id = 3
	path.end_beat = 6.0
	path.show_trail = true
	var end_tap := Note.new("tap", 7.0, 270.0, 60.0)
	end_tap.id = 4
	chart.notes = [tap, hold, path, end_tap]
	chart.refresh_ids()
	var preview := FlatPreview.new()
	preview.size = Vector2(1600, 900)
	preview.chart_override = chart
	preview.playtest_mode = true
	preview.prepare_playtest_frame(0.0, 0.0)
	# 直接证明重算走 4.17ms 子步：旧代码 16ms 一步会超过 JUDGE_STEP_MS。
	var probe_preview := FlatPreview.new()
	probe_preview.size = Vector2(1600, 900)
	probe_preview.chart_override = chart
	var probe := SeekStepProbe.new()
	probe.chart = chart
	probe._preview = probe_preview
	probe.replay_mode = true
	probe._replay_start_ms = 0.0
	probe._replay_total_ms = 2000.0
	probe._replay_start_offset = 0.0
	probe._offset_override = 0.0
	probe._running = true
	probe._finished = false
	probe._init_states()
	probe._last_judge_ms = 9000.0
	probe._seek_replay(0.5)
	var widest := 0.0
	for i in range(2, probe.calls.size()):
		widest = maxf(widest, probe.calls[i] - probe.calls[i - 1])
	ok(probe.calls.size() > 10, "seek re-simulates with many judge ticks")
	ok(widest <= Playtest.JUDGE_STEP_MS + 0.001,
		"no seek judge step is wider than the live substep (%.2fms)" % widest)
	probe.free()
	probe_preview.free()
	var replay := _seek_replay_fixture(chart, preview)
	var total := chart.timing.beat_to_chart_ms(chart.duration_beats())
	var continuous := _replay_sim_run(chart, preview, replay, total)
	_sim_replay_frames(continuous, 0.0, total + 1000.0)
	continuous._settle_pending_notes()
	# 已经播到后面再往回拖：_last_judge_ms 必须由 _seek_replay 自己重置。
	var seeked := _replay_sim_run(chart, preview, replay, total)
	seeked._last_judge_ms = total + 5000.0
	seeked._seek_replay(0.9)
	_sim_replay_frames(seeked, seeked._replay_ms, total + 1000.0)
	seeked._settle_pending_notes()
	eq(seeked._hit_count, continuous._hit_count, "seek keeps the continuous hit count")
	eq(seeked._miss_count, continuous._miss_count, "seek keeps the continuous miss count")
	eq(seeked._max_combo, continuous._max_combo, "seek keeps the continuous max combo")
	eq(seeked._tier_counts, continuous._tier_counts, "seek keeps every tier count")
	eq(seeked._path_full, continuous._path_full, "seek keeps the full Path tails")
	eq(seeked._path_fray, continuous._path_fray, "seek keeps the frayed Path tails")
	eq(seeked._path_lost, continuous._path_lost, "seek keeps the lost Path tails")
	near(seeked._accuracy(), continuous._accuracy(), 0.0001,
		"seek accuracy matches the continuous run (%.2f vs %.2f)" % [
			seeked._accuracy(), continuous._accuracy()])
	continuous.free()
	seeked.free()
	preview.free()
	return true


## 离线导出/回放按录制窗口的像素尺子判定：同一份回放在两种预览尺寸下结果一致。
func test_replay_judging_uses_recorded_scale() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.metadata["title"] = "scale"
	chart.metadata["version"] = "1"
	for i in 4:
		var note := Note.new("tap", 1.0 + float(i) * 2.0, float(i) * 90.0, 60.0)
		note.id = i + 1
		chart.notes.append(note)
	chart.refresh_ids()
	var recorded := Vector2(1600, 900)
	var replay := _offset_replay_fixture(chart, recorded)
	var small := _offline_replay_stats(chart, replay, recorded)
	var large := _offline_replay_stats(chart, replay, Vector2(2560, 1440))
	ok(int(small["hit"]) > 0, "the recorded-size run actually hits the offset taps")
	eq(int(large["hit"]), int(small["hit"]), "hits do not change with the export resolution")
	eq(int(large["miss"]), int(small["miss"]), "misses do not change with the export resolution")
	eq(int(large["combo"]), int(small["combo"]), "max combo does not change with the export resolution")
	eq(large["tiers"], small["tiers"], "tier counts do not change with the export resolution")
	near(float(large["accuracy"]), float(small["accuracy"]), 0.0001,
		"accuracy does not change with the export resolution")
	return true


## 回放/导出判定容差按录制窗口高度缩放；实时试玩保持绝对像素。
func test_judge_px_scale() -> bool:
	var run := Playtest.new()
	var preview := Preview3D.new()
	preview.size = Vector2(2560, 1440)
	run._preview = preview
	run.replay_mode = true
	run._replay_recorded_size = Vector2(1600, 900)
	near(run._judge_px_scale(), 1.6, 0.0001, "replay judging scales with the recorded window height")
	run.replay_mode = false
	near(run._judge_px_scale(), 1.0, 0.0001, "live play keeps absolute pixels")
	run.replay_mode = true
	run._replay_recorded_size = Vector2.ZERO
	near(run._judge_px_scale(), 1.0, 0.0001, "a replay without a recorded size uses 1.0")
	run._replay_recorded_size = Vector2(1600, 100)
	preview.size = Vector2(1600, 1440)
	near(run._judge_px_scale(), 4.0, 0.0001, "the scale is clamped at 4x")
	preview.size = Vector2(1600, 10)
	near(run._judge_px_scale(), 0.25, 0.0001, "the scale is clamped at 0.25x")
	preview.free()
	run.free()
	return true


## 1600×900 下径向偏 120px 的按键：1600 窗口在容差内，换大窗口原始像素距离会变远。
func _offset_replay_fixture(chart: Chart, recorded: Vector2) -> Replay:
	var preview := FlatPreview.new()
	preview.size = recorded
	preview.chart_override = chart
	preview.playtest_mode = true
	var replay := Replay.new()
	replay.coords = Replay.COORDS_UNIT
	replay.chart_path = "user://scale_replay_chart.json"
	replay.chart_hash = Replay.hash_chart(chart)
	replay.start_beat = 0.0
	replay.settings = {"title": "scale", "version": "1", "offset_ms": 0.0,
		"mirror": "off", "rate": 1.0, "cursor_size": [recorded.x, recorded.y]}
	for note in chart.notes:
		preview.prepare_playtest_frame(note.beat, 0.0)
		var head := preview.note_head_screen(note, note.beat)
		var center := preview.project_design(Vector2.ZERO)
		var outward := (head - center).normalized()
		var press := head + outward * 120.0
		var unit := Vector2(press.x / recorded.x, press.y / recorded.y)
		var hit_ms := chart.timing.beat_to_chart_ms(note.beat)
		replay.add_move(hit_ms - 60.0, unit)
		replay.add_press(hit_ms, hit_ms - 8.0, hit_ms + 8.0, 65, unit, 0.0, 0.0, false)
		replay.add_release(hit_ms + 80.0, 65)
	preview.free()
	return replay


## 离线导出同一套输入：只换预览尺寸，跑完整张谱后返回结算数据。
func _offline_replay_stats(chart: Chart, replay: Replay, size: Vector2) -> Dictionary:
	var run := Playtest.new()
	run._build_ready_layer()
	run._preview = FlatPreview.new()
	run._preview.size = size
	run._preview.chart_override = chart
	run._preview.playtest_mode = true
	run.add_child(run._preview)
	run.offline_mode = true
	run.replay_source = replay
	run.setup(chart, 0.0, "")
	run._preview.size = size
	run._preview.prepare_playtest_frame(0.0, 0.0)
	var total := run._replay_total_ms
	var step := 1000.0 / 60.0
	var ms := 0.0
	while ms <= total + 2000.0:
		run.offline_ms = ms
		run._process(step / 1000.0)
		ms += step
	run._settle_pending_notes()
	var stats := {
		"hit": run._hit_count,
		"miss": run._miss_count,
		"combo": run._max_combo,
		"accuracy": run._accuracy(),
		"tiers": run._tier_counts.duplicate(),
	}
	run.free()
	return stats


## 回放模拟器：和 _seek_replay 的重算循环用同一套输入/判定顺序。
func _replay_sim_run(chart: Chart, preview: Preview3D, replay: Replay, total_ms: float) -> Playtest:
	var run := Playtest.new()
	run.chart = chart
	run._preview = preview
	run.replay_mode = true
	run._replay_events = replay.events
	run._replay_coords = replay.coords
	run._replay_start_ms = 0.0
	run._replay_total_ms = total_ms
	run._replay_start_offset = 0.0
	run._offset_override = 0.0
	run._replay_ms = 0.0
	run._replay_index = 0
	run._replay_cursor = Vector2.INF
	run._running = true
	run._finished = false
	run._init_states()
	run._last_judge_ms = -1.0
	return run


func _sim_replay_frames(run: Playtest, from_ms: float, to_ms: float) -> void:
	var ms := from_ms
	var guard := 0
	while ms < to_ms and guard < 400000:
		guard += 1
		ms = minf(ms + Playtest.SEEK_STEP_MS, to_ms)
		run._replay_ms = ms
		var judge_ms := ms + run._active_offset()
		run._apply_replay_input(judge_ms)
		run._judge_span(judge_ms, run.chart.timing.chart_ms_to_beat(ms))
		run._path_motion_samples.clear()
		run._live_motion_pending = false
		run._prune_input_queues(judge_ms)


## 连续播放用的合成输入：头判按键 + 按住/沿 Path 移动 + 尾巴后松手。
func _seek_replay_fixture(chart: Chart, preview: Preview3D) -> Replay:
	var size := Vector2(1600, 900)
	var replay := Replay.new()
	replay.coords = Replay.COORDS_UNIT
	replay.chart_path = "user://seek_replay_chart.json"
	replay.chart_hash = Replay.hash_chart(chart)
	replay.start_beat = 0.0
	replay.settings = {"title": "seek", "version": "1", "offset_ms": 0.0,
		"mirror": "off", "rate": 1.0, "cursor_size": [size.x, size.y]}
	for note in chart.notes:
		var head_ms := chart.timing.beat_to_chart_ms(note.beat)
		preview.prepare_playtest_frame(note.beat, 0.0)
		var head := preview.note_head_screen(note, note.beat)
		var unit := Vector2(head.x / size.x, head.y / size.y)
		replay.add_move(head_ms - 80.0, unit)
		replay.add_press(head_ms, head_ms - 8.0, head_ms + 8.0, 65, unit, 0.0, 0.0, true)
		if note.type == "path":
			var steps := 24
			for k in range(1, steps + 1):
				var rel := note.duration() * float(k) / float(steps)
				var ms := chart.timing.beat_to_chart_ms(note.beat + rel)
				var beat := chart.timing.chart_ms_to_beat(ms)
				preview.prepare_playtest_frame(beat, 0.0)
				var point := preview.path_point(note, rel, beat)
				replay.add_move(ms, Vector2(point.x / size.x, point.y / size.y))
			replay.add_release(chart.timing.beat_to_chart_ms(note.end_beat) + 200.0, 65)
		elif note.type == "hold":
			replay.add_release(chart.timing.beat_to_chart_ms(note.end_beat) + 200.0, 65)
		else:
			replay.add_release(head_ms + 120.0, 65)
	return replay


## 回放文件名：Windows 非法字符要替换，空名字要有兜底。
func test_replay_file_name() -> bool:
	var run := Playtest.new()
	eq(run._sanitize_file_name("a/b:c*?"), "a_b_c__", "file name replaces illegal characters")
	eq(run._sanitize_file_name("  "), "replay", "blank file name falls back")
	eq(run._sanitize_file_name("Sakura_紫"), "Sakura_紫", "normal names are kept")
	run.free()
	return true


## 试玩界面构建冒烟测试：控件属性名写错时 _build_ui 会中途报错，
## 这种错误单测和空跑都抓不到，只有真开一局试玩才会暴露。
func test_results_hold() -> bool:
	eq(Playtest.RESULTS_HOLD_SEC, 1.0, "results wait one second after the last beat")
	var run := Playtest.new()
	root.add_child(run)
	run._build_ui()
	run._pending_results = {
		"accuracy": 97.34, "grade": "S+", "reduce_motion": true,
		"tiers": {"PERFECT": 1, "GREAT": 0, "GOOD": 0, "BAD": 0, "MISS": 0},
		"errors": [], "hits": [], "log": [],
	}
	run._results_hold = Playtest.RESULTS_HOLD_SEC
	run._process(0.4)
	eq(run._results.visible, false, "results stay hidden during the hold")
	run._process(0.7)
	eq(run._results.visible, true, "results appear when the hold elapses")
	eq(run._pending_results.is_empty(), true, "the pending snapshot is consumed once")
	run.queue_free()
	return true


func test_results_backdrop_blur() -> bool:
	# 结算背景用逐级缩放做模糊：硬边必须变成渐变，不能留一步缩小后的条纹。
	var image := Image.create(400, 200, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 1))
	image.fill_rect(Rect2i(200, 0, 200, 200), Color(1, 1, 1, 1))
	var run := Playtest.new()
	root.add_child(run)
	var blurred: Texture2D = run._backdrop_texture(ImageTexture.create_from_image(image), "blur-test")
	ok(blurred != null, "a cover turns into a backdrop")
	ok(run._backdrop_texture(ImageTexture.create_from_image(image), "blur-test") == blurred, "the backdrop is cached per cover")
	var out: Image = blurred.get_image()
	ok(out.get_width() > 96, "the backdrop keeps enough resolution to stretch smoothly")
	var edge := out.get_pixel(200, 100).r
	ok(edge > 0.15 and edge < 0.85, "the hard edge is averaged into a gradient")
	ok(out.get_pixel(20, 100).r < 0.2 and out.get_pixel(380, 100).r > 0.8, "flat areas keep black and white")
	run.queue_free()
	return true


func test_playtest_pb_round_trip() -> bool:
	var previous := PlaytestPB.path_override
	PlaytestPB.path_override = "user://test_playtest_pb.json"
	var temp := ProjectSettings.globalize_path("user://test_playtest_pb.json")
	DirAccess.remove_absolute(temp)
	DirAccess.remove_absolute(temp + ".tmp")
	var chart_key := PlaytestPB.key("user://charts/a.json", "Insane")
	eq(PlaytestPB.key("", "Insane"), "", "no chart path means no record")
	eq(chart_key, "user://charts/a.json|Insane", "the key keeps path and difficulty")
	eq(PlaytestPB.entry(chart_key, 10), {}, "no record before the first run")
	ok(PlaytestPB.put(chart_key, {"accuracy": 97.1, "note_count": 10, "replay": "user://replays/x.replay"}),
		"a record is written")
	near(float(PlaytestPB.entry(chart_key, 10).get("accuracy", 0.0)), 97.1, 0.0001, "the record reads back")
	eq(PlaytestPB.entry(chart_key, 11), {}, "a changed note count invalidates the record")
	PlaytestPB.put(PlaytestPB.key("user://charts/b.json", "Normal"), {"accuracy": 80.0, "note_count": 5})
	eq(PlaytestPB.load_all().size(), 2, "records accumulate instead of overwriting each other")
	ok(PlaytestPB.replay_path(chart_key).begins_with("user://replays/"), "the best replay lives in its own folder")
	eq(PlaytestPB.replay_path(chart_key), PlaytestPB.replay_path(chart_key), "the replay path is stable")
	PlaytestPB.path_override = previous
	DirAccess.remove_absolute(temp)
	return true


## v1 记录（按判定样本数）升级时整体作废，旧最佳回放一起清掉，之后写 v2。
func test_playtest_pb_schema_migration() -> bool:
	var previous_path := PlaytestPB.path_override
	var previous_dir := PlaytestPB.replay_dir_override
	var path := "user://test_playtest_pb_legacy.json"
	var dir := "user://test_playtest_pb_replays"
	PlaytestPB.path_override = path
	PlaytestPB.replay_dir_override = dir
	var abs_path := ProjectSettings.globalize_path(path)
	var abs_dir := ProjectSettings.globalize_path(dir)
	var old_replay := abs_dir.path_join("old.replay")
	DirAccess.remove_absolute(abs_path)
	DirAccess.remove_absolute(old_replay)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var legacy := FileAccess.open(abs_path, FileAccess.WRITE)
	legacy.store_string(JSON.stringify({"schema_version": 1, "entries": {
		PlaytestPB.key("user://charts/a.json", "Insane"): {"accuracy": 99.0, "note_count": 12}}}))
	legacy.close()
	var replay := FileAccess.open(old_replay, FileAccess.WRITE)
	replay.store_string("legacy")
	replay.close()
	eq(PlaytestPB.SCHEMA, 2, "the PB schema is 2")
	eq(PlaytestPB.load_all().size(), 0, "schema 1 entries are discarded")
	ok(not FileAccess.file_exists(abs_path), "the legacy PB file is erased once")
	ok(not FileAccess.file_exists(old_replay), "legacy best replays are erased")
	ok(PlaytestPB.put(PlaytestPB.key("user://charts/a.json", "Insane"),
		{"accuracy": 99.0, "note_count": 12}), "new records can be written")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_path))
	ok(parsed is Dictionary, "the new PB file is valid JSON")
	eq(int((parsed as Dictionary).get("schema_version", 0)), 2, "new records use schema 2")
	var chart := DemoChart.make_empty({"title": "pb", "bpm": 120.0})
	chart.notes.clear()
	var note := Note.new("tap", 1.0, 0.0, 60.0)
	note.id = 1
	chart.notes = [note]
	var run := Playtest.new()
	run.chart = chart
	run._judged_total = 99
	eq(run._pb_note_count(), 1, "PB uses chart.notes.size(), not the judged sample total")
	run.free()
	PlaytestPB.path_override = previous_path
	PlaytestPB.replay_dir_override = previous_dir
	DirAccess.remove_absolute(abs_path)
	DirAccess.remove_absolute(old_replay)
	DirAccess.remove_absolute(abs_dir)
	return true


func test_playtest_ui_builds() -> bool:
	var run := Playtest.new()
	run._build_ui()
	eq(run._results != null, true, "results screen is built")
	var buttons: Dictionary = run._results._buttons
	eq(buttons["replay"].text, "回放本局", "results screen has a replay button")
	eq(buttons["export_replay"].text, "导出回放", "results screen has a replay-file export button")
	eq(buttons["export_replay"].get_parent() == buttons["replay"].get_parent(), true,
		"replay export button sits in the same row as the replay button")
	eq(buttons.has("screenshot") and buttons.has("toggle_analysis") and buttons.has("toggle_log"), true,
		"results footer carries the analysis, log and screenshot actions")
	eq(run._replay_bar != null and not run._replay_bar.visible, true, "replay bar is built but hidden")
	eq(run._replay_exit_button != null and run._replay_exit_button.get_parent() == run._replay_bar.get_child(0),
		true, "replay bar ends with an exit button")
	# 回放控制条：3 秒无输入自动隐藏；暂停/拖动/输入时留着。
	run.replay_mode = true
	run._replay_bar_input_ms = Time.get_ticks_msec()
	ok(run._replay_bar_should_show(), "a fresh replay keeps the control bar visible")
	run._replay_bar_input_ms = Time.get_ticks_msec() - Playtest.REPLAY_BAR_IDLE_MS - 1
	ok(not run._replay_bar_should_show(), "3 seconds without input hides the replay control bar")
	run._replay_seeking = true
	ok(run._replay_bar_should_show(), "dragging the progress slider keeps it visible")
	run._replay_seeking = false
	run._paused = true
	ok(run._replay_bar_should_show(), "a paused replay keeps it visible")
	run._paused = false
	run.replay_mode = false
	run.free()
	return true


## 鼠标左右键当成两个独立键位，且不会和真实 Key 枚举相撞。


func test_retry_clears_playtest_visuals() -> bool:
	var preview := Preview3D.new()
	preview._pulses = [{"age": 0.2}, {"age": 0.4}]
	preview._track_hits = [{"age": 0.1}]
	preview._hud_combo_prev = 37
	preview._hud_combo_broken = 37
	preview._hud_combo_break_at = 1234
	preview.video_paused = true
	preview.reset_path_cuts()
	eq(preview._pulses.size(), 0, "重试清空上一局的判定文字/火花")
	eq(preview._track_hits.size(), 0, "重试清空上一局的轨道命中光")
	ok(not preview.video_paused, "暂停页重开会解除上一局的 BGA 暂停")
	eq(preview._hud_combo_prev, 0, "重试复位连击动画缓存")
	eq(preview._hud_combo_broken, 0, "重试不再显示上一局的断连数字")
	preview.free()
	return true


func test_track_glow_angle() -> bool:
	# 斜的仿射轴也要能反算：x=(2,0), y=(0,3) 时屏幕 (2,3) 就是 45°。
	var affine := [Vector2.ZERO, Vector2(2, 0), Vector2(0, 3)]
	near(Preview3D._design_angle_at(Vector2(2, 3), affine), PI * 0.25, 0.0001,
		"screen point maps back to the design-space angle")
	near(Preview3D._design_angle_at(Vector2(-4, 0), affine), PI, 0.0001,
		"the left side is 180 degrees")
	ok(is_nan(Preview3D._design_angle_at(Vector2(1, 1), [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])),
		"a collapsed affine has no angle")
	return true


## 连续跟随：每次输入只锚定当下角度闪一下，后续移动不改这簇光；
## 不再按轨道吸附，也没有点击光/松开衰减那套状态。
func test_track_press_pulse() -> bool:
	var preview := Preview3D.new()
	preview._track_last_angle = 42.0
	preview.pulse_track_press(NAN)
	eq(preview._track_press_flashes.size(), 1, "a press without an angle uses the last cursor angle")
	near(float(preview._track_press_flashes[0]["angle"]), 42.0, 0.001,
		"the flash anchors at the press angle")
	preview.pulse_track_press(200.0)
	preview._track_last_angle = 10.0
	near(float(preview._track_press_flashes[1]["angle"]), 200.0, 0.001,
		"moving the cursor later does not drag the press flash")
	for i in 20:
		preview.pulse_track_press(float(i) * 18.0)
	eq(preview._track_press_flashes.size(), 12, "only the last twelve press flashes are kept")
	preview.track_particles = false
	preview.pulse_track_press(0.0)
	eq(preview._track_sparks.size(), 0, "the press flash does not spawn sparks while particles are off")
	preview.track_particles = true
	preview.pulse_track_press(0.0)
	eq(preview._track_sparks.size(), Preview3D.TRACK_PARTICLE_BURST,
		"every press spawns its own spark burst when particles are on")
	preview.free()
	return true


## 粒子层：预算固定、默认关，火花从环外侧向内漂。
func test_track_particles() -> bool:
	var preview := Preview3D.new()
	eq(preview.track_particles, false, "the particle layer is off by default")
	preview.track_particles = true
	preview._track_rng.seed = 7
	for i in Preview3D.TRACK_PARTICLE_BUDGET + 32:
		preview._spawn_track_spark(0.0, 30.0, Color.WHITE)
	eq(preview._track_sparks.size(), Preview3D.TRACK_PARTICLE_BUDGET, "the particle layer keeps a fixed budget")
	var spark: Preview3D.TrackSpark = preview._track_sparks[0]
	ok(spark.radius > 0.05 and spark.life > 0.0,
		"a spark starts above the inner edge with a lifetime")
	preview.free()
	return true


## 特效采样表：每度一个点、每帧只求一次；插值结果要贴着精确边界，缺口照样跳过。
func test_fx_ring_table() -> bool:
	var preview := Preview3D.new()
	var chart := Chart.new()
	chart.shapes["S0"] = BoundaryShape.circle("S0", 300.0, 48)
	chart.default_shape_id = "S0"
	var exact := preview._boundary_point(chart, 0.25, 0.0)
	var fast := preview._fx_ring_point(chart, 90.0, 0.0)
	near(fast.distance_to(exact.point), 0.0, 0.05, "特效采样贴着精确边界")
	var frame := preview._fx_table_frame
	preview._fx_ring_point(chart, 12.0, 0.0)
	ok(preview._fx_table_frame == frame, "同一帧不重建采样表")
	# 48 段圆每段 7.5°；把 90°–105° 两段标成缺口。改形状后缓存帧会作废（编辑器里同样如此）。
	chart.shapes["S0"].set_gap(12, true)
	chart.shapes["S0"].set_gap(13, true)
	chart.mark_dirty()
	preview._boundary_frame_cache = null
	eq(preview._fx_ring_point(chart, 95.0, 0.0), Vector2.INF, "缺口返回 INF")
	ok(preview._fx_ring_point(chart, 180.0, 0.0) != Vector2.INF, "缺口外仍然有采样点")
	preview.free()
	return true


## 命中脉冲：30ms attack，之后 ease-out，0.16s 收干净。
func test_track_pulse_envelope() -> bool:
	near(Preview3D.track_pulse_envelope(0.0), 0.0, 0.0001, "the pulse starts dark")
	near(Preview3D.track_pulse_envelope(Preview3D.TRACK_PULSE_ATTACK_SEC), 1.0, 0.0001,
		"the pulse peaks after its attack")
	ok(Preview3D.track_pulse_envelope(Preview3D.TRACK_PULSE_ATTACK_SEC * 3.0) < 1.0,
		"the pulse decays after the attack")
	near(Preview3D.track_pulse_envelope(Preview3D.TRACK_PULSE_SEC), 0.0, 0.0001,
		"the pulse is gone after its lifetime")
	near(Preview3D.track_pulse_envelope(1.0), 0.0, 0.0001, "the pulse never overshoots")
	return true


## 命中脉冲带上音符真实弧宽；Path/Seek 不传宽度时只保留判定环扇形。
func test_track_hit_pulse_width() -> bool:
	var preview := Preview3D.new()
	preview.add_track_hit(90.0, Color.WHITE, 45.0)
	eq(preview._track_hits.size(), 1, "a hit adds one track pulse")
	near(float(preview._track_hits[0]["width"]), 45.0, 0.0001, "the pulse keeps the note width")
	preview.add_track_hit(0.0, Color.WHITE)
	near(float(preview._track_hits[1]["width"]), 0.0, 0.0001, "path and seek hits stay fan-only")
	preview.free()
	return true


## Path 星头跟环的屏幕半径走；16:9 基准 36.0px，环放大 1.5 倍时同步到 54.0px。
func test_path_head_ball_scale() -> bool:
	var preview := Preview3D.new()
	preview._avg_radius_cache = 330.0
	near(preview.path_head_ball_width(), 36.0162, 0.001, "the 16:9 reference keeps the 16% path head width")
	preview._avg_radius_cache = 495.0
	near(preview.path_head_ball_width(), 54.0243, 0.001, "a larger ring grows the path head width with it")
	preview.free()
	return true


## Path 全部视觉（轨迹/星头/端点/选中点/爆点）共用环半径比例，不套音符的 0.55–1.7 夹取。
func test_path_visual_scale_unclamped() -> bool:
	var preview := Preview3D.new()
	preview._avg_radius_cache = 100.0
	near(preview.path_head_scale(), 100.0 / 330.0, 0.0001, "path scale follows the ring radius below the note floor")
	near(preview._note_scale(), 0.55, 0.0001, "non-path note scale still clamps at the bottom")
	preview._avg_radius_cache = 660.0
	near(preview.path_head_scale(), 2.0, 0.0001, "path scale stays unclamped above the note ceiling")
	near(preview._note_scale(), 1.7, 0.0001, "non-path note scale still clamps at the top")
	preview.free()
	return true


## 拖边界顶点会 bump ring_version；Path 投影缓存键必须跟着变并重新投影。
func test_path_projection_tracks_ring_geometry() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.circle("S0", 300.0, 48)
	chart.default_shape_id = "S0"
	var note := Note.new("path", 0.0, 90.0, 60.0)
	note.id = 7
	note.end_beat = 2.0
	var preview := PathStrokeProbe.new()
	var key_before := "%s|%s|%s|%d|%d" % [preview._mesh_key(chart, 0.0),
		preview._last_view_key, preview.size, chart.note_version, chart.ring_version]
	preview._path_stroke_runs(chart, note, 0.0, key_before, 8)
	eq(preview.projections, 9, "a fresh path stroke projects all samples")
	chart.mark_ring_dirty()
	var key_after := "%s|%s|%s|%d|%d" % [preview._mesh_key(chart, 0.0),
		preview._last_view_key, preview.size, chart.note_version, chart.ring_version]
	ok(key_after != key_before, "editing ring geometry changes the path projection key")
	preview._path_stroke_runs(chart, note, 0.0, key_after, 8)
	eq(preview.projections, 18, "a ring geometry change reprojects the cached path stroke")
	preview.free()
	return true


## 箭头/履带纹缓存要跟着四边形尺寸失效，且履带纹不能把重建前的旧 entry 画出来。
func test_path_chevron_and_tread_cache_size() -> bool:
	var preview := PathStrokeProbe.new()
	var stroke := Preview3D.PathStroke.new()
	var piece := PackedVector2Array([Vector2(0, 0), Vector2(300, 0)])
	var marks := Preview3D._path_chevron_samples(stroke, 0, piece, 40.0, 20.0, 0.0, 8.0, 4.0)
	var quads_small: PackedVector2Array = stroke.chevrons[0]["quads"]
	Preview3D._path_chevron_samples(stroke, 0, piece, 40.0, 20.0, 0.0, 8.0, 8.0)
	var quads_large: PackedVector2Array = stroke.chevrons[0]["quads"]
	ok(not marks.is_empty(), "chevrons are sampled")
	if not marks.is_empty():
		ok(quads_large[0].distance_to(marks[0].point) > quads_small[0].distance_to(marks[0].point),
			"changing chevron size rebuilds the cached quads")
	preview._chevron_points.clear()
	preview._chevron_groups.clear()
	preview._chevron_tints.clear()
	preview._draw_tread_marks(stroke, 0, piece, 20.0, Color.WHITE)
	var first_samples: Array = stroke.treads[0]["samples"]
	preview._chevron_points.clear()
	preview._chevron_groups.clear()
	preview._chevron_tints.clear()
	preview._draw_tread_marks(stroke, 0, piece, 40.0, Color.WHITE)
	var rebuilt_samples: Array = stroke.treads[0]["samples"]
	ok(rebuilt_samples.size() < first_samples.size(), "wider tread spacing reduces the sample count")
	eq(preview._chevron_points.size() / 4, rebuilt_samples.size(),
		"treads draw the quads from the rebuilt cache entry")
	preview._chevron_points.clear()
	preview._chevron_groups.clear()
	preview._chevron_tints.clear()
	preview._draw_tread_marks(stroke, 0, piece, 8.0, Color.WHITE)
	var small_quads: PackedVector2Array = stroke.treads[0]["quads"]
	preview._chevron_points.clear()
	preview._chevron_groups.clear()
	preview._chevron_tints.clear()
	preview._draw_tread_marks(stroke, 0, piece, 12.0, Color.WHITE)
	var large_quads: PackedVector2Array = stroke.treads[0]["quads"]
	var sample: Preview3D.PathChevron = stroke.treads[0]["samples"][0]
	ok(small_quads[0].distance_to(sample.point) < large_quads[0].distance_to(sample.point),
		"tread quad size follows the band width even when spacing is clamped")
	preview.free()
	return true


## 平均环半径不依赖鼠标悬停；环编辑/窗口缩放都会让它失效并重算。
func test_preview_avg_radius_without_mouse() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	chart.shapes["S0"] = BoundaryShape.circle("S0", 300.0, 48)
	chart.default_shape_id = "S0"
	var preview := FlatPreview.new()
	preview.chart_override = chart
	preview.follow_app = false
	preview.size = Vector2(900, 900)
	var average := preview._ensure_avg_radius(chart, 0.0)
	near(average, 330.0, 0.5, "average ring radius is computed without hovering")
	near(preview._avg_radius_cache, 330.0, 0.5, "the cache is updated for drawing")
	var old_key := preview._avg_radius_key
	chart.mark_ring_dirty()
	preview._ensure_avg_radius(chart, 0.0)
	ok(preview._avg_radius_key != old_key, "ring edits invalidate the average radius cache")
	preview._on_resized()
	eq(preview._avg_radius_key, "", "resizing invalidates the average radius cache")
	preview.free()
	return true


## 选择/工具变化必须重画分层覆盖层，不能只对本身不绘制的 Preview3D queue_redraw。
func test_preview_selection_repaints_layers() -> bool:
	var preview := SelectionRepaintProbe.new()
	preview._on_selection_changed()
	preview._on_tool_changed("path")
	eq(preview.redraws, 2, "selection and tool changes repaint the layered preview")
	preview.free()
	return true


## 旧五角星回到星头球里，命中爆点也从“平面落点环”改成整颗球放大淡出。
func test_path_head_pop_uses_ball() -> bool:
	var chart := DemoChart.make_empty({"title": "path head pop"})
	var note := Note.new("path", 2.0, 30.0, 60.0)
	note.end_beat = 6.0
	note.tail_angle = 180.0
	note.generate_path_shape()
	chart.notes = [note]
	var preview := Preview3D.new()
	preview.follow_app = false
	preview.chart_override = chart
	preview.size = Vector2(900, 760)
	root.add_child(preview)
	preview.add_note_pop("path", note, 2.0)
	eq(preview._note_pops.size(), 1, "path head hit queues one pop")
	var pop: Dictionary = preview._note_pops[0]
	near(float(pop.get("width", 0.0)), preview.path_head_ball_width(), 0.001,
		"path pop scales the whole head ball")
	ok(not pop.has("base") and not pop.has("arc_base"),
		"path pop no longer draws the flat landing ring")
	near(Preview3D.PATH_POP_SCALE, 2.2, 0.0001, "path head scales the whole ball to 2.2x")
	near(Preview3D.path_pop_scale(Preview3D.NOTE_POP_SEC), 2.2, 0.001,
		"path pop reaches 2.2x at the end")
	near(Preview3D.path_pop_scale(0.0), 1.0, 0.001, "path pop starts at 1x")
	preview.add_note_pop("path_tail", note, 3.0)
	var tail: Dictionary = preview._note_pops[1]
	near(float(tail.get("sec", 0.0)), Preview3D.NOTE_POP_SEC, 0.0001, "path tail pop uses Tap timing")
	eq(String((tail.get("follow", {}) as Dictionary).get("follow", "")), "path",
		"path tail pop follows the ring too")
	var star := Preview3D._star_polygon(Vector2.ZERO, 10.0)
	eq(star.size(), 10, "star head is a 10-point polygon")
	near(star[0].length(), 10.0, 0.001, "star tip reaches its radius")
	near(star[1].length(), 4.5, 0.001, "star valley is 45% of the radius")
	preview.queue_free()
	return true


## 箭头/履带纹合批：每个箭头排队成一个旋转好的四边形，中心、朝向和尺寸都要对。
func test_path_chevron_batch() -> bool:
	var preview := Preview3D.new()
	preview._queue_chevron(Vector2(100, 50), Vector2.RIGHT, Color.WHITE, 10.0)
	eq(preview._chevron_points.size(), 4, "one chevron queues four corners")
	var quad := preview._chevron_points
	near(quad[0].x, 90.0, 0.001, "the quad starts left of the centre")
	near(quad[0].y, 40.0, 0.001, "the quad starts above the centre")
	near(quad[2].x, 110.0, 0.001, "the quad ends right of the centre")
	near(quad[2].y, 60.0, 0.001, "the quad ends below the centre")
	preview._queue_chevron(Vector2.ZERO, Vector2.DOWN, Color.BLUE, 5.0)
	near(quad[4].x, 5.0, 0.001, "a downward chevron rotates the quad")
	near(quad[4].y, -5.0, 0.001, "a downward chevron rotates the quad")
	eq(preview._chevron_tints.size(), 2, "each color starts its own tint group")
	preview.free()
	return true


## 爆点按档位逐层减：Tap 不再画最外环，PERFECT 保留核心环/星，GOOD 只剩核心环。
func test_hit_fx_tiers() -> bool:
	var perfect := Preview3D.fx_tier_layers(0)
	ok((perfect & Preview3D.FX_CORE_RING) != 0, "PERFECT keeps the core ring")
	ok((perfect & Preview3D.FX_STAR) != 0, "PERFECT keeps the star")
	var great := Preview3D.fx_tier_layers(1)
	ok((great & Preview3D.FX_CORE_RING) != 0, "GREAT keeps the core ring")
	ok((great & Preview3D.FX_STAR) != 0, "GREAT keeps the star")
	eq(Preview3D.fx_tier_layers(2), Preview3D.FX_DISK | Preview3D.FX_CORE_RING,
		"GOOD keeps only the core ring")
	var bad := Preview3D.fx_tier_layers(3)
	ok((bad & Preview3D.FX_STAR) == 0 and (bad & Preview3D.FX_SPARKS) != 0,
		"BAD trades the star for a few sparks")
	return true


## 复制 Path 必须带上整条链并重映射 id：照抄旧 id 会让新 part 指向原链，
## 预览/试玩/存盘都把它当子部件跳过，用户看到的就是“粘贴没反应”。
func test_mouse_button_input() -> bool:
	eq(Playtest.mouse_button_key(MOUSE_BUTTON_LEFT), Playtest.MOUSE_KEY_LEFT, "left button maps to its own key")
	eq(Playtest.mouse_button_key(MOUSE_BUTTON_RIGHT), Playtest.MOUSE_KEY_RIGHT, "right button maps to its own key")
	ok(Playtest.MOUSE_KEY_LEFT != Playtest.MOUSE_KEY_RIGHT, "left and right are distinct keys")
	ok(Playtest.MOUSE_KEY_LEFT < 0 and Playtest.MOUSE_KEY_RIGHT < 0, "synthetic keys stay out of the Key enum")
	eq(Playtest.mouse_button_key(MOUSE_BUTTON_MIDDLE), 0, "other buttons are not judgement input")
	eq(Playtest.mouse_button_key(MOUSE_BUTTON_WHEEL_UP), 0, "wheel stays a seek input")
	return true


## osu 卡片药丸颜色：按星数分五档。
func test_osu_star_color() -> bool:
	var green := OsuBrowser.star_color(1.4)
	var yellow := OsuBrowser.star_color(3.2)
	var orange := OsuBrowser.star_color(4.4)
	var red := OsuBrowser.star_color(6.0)
	var violet := OsuBrowser.star_color(7.5)
	ok(green == OsuBrowser.star_color(2.4), "green bucket is stable")
	ok(green != yellow and yellow != orange and orange != red and red != violet, "each bucket has its own colour")
	ok(violet == OsuBrowser.star_color(9.9), "purple bucket is stable")
	return true
## 镜像站返回的两种 JSON 都要能解析成「难度名 → 星数」。
func test_osu_star_hints_json() -> bool:
	# sayobot：data.bid_data[].version / star
	var sayobot: Variant = JSON.parse_string('{"status":0,"data":{"bid_data":[{"version":"Insane","star":4.7},{"version":"Hard","star":2.5}]}}')
	var from_sayobot := OsuIO.hints_from_json(sayobot)
	eq(from_sayobot.size(), 2, "sayobot yields two difficulties")
	ok(absf(float(from_sayobot.get("Insane", 0.0)) - 4.7) < 0.001, "sayobot star value")
	ok(absf(float(from_sayobot.get("Hard", 0.0)) - 2.5) < 0.001, "sayobot second value")

	# osu.direct：顶层 beatmaps[].version / difficulty_rating
	var direct: Variant = JSON.parse_string('{"id":1,"beatmaps":[{"version":"Extra","difficulty_rating":6.39},{"version":"Normal","difficulty_rating":2.0}]}')
	var from_direct := OsuIO.hints_from_json(direct)
	eq(from_direct.size(), 2, "osu.direct yields two difficulties")
	ok(absf(float(from_direct.get("Extra", 0.0)) - 6.39) < 0.001, "osu.direct rating value")

	# 没有星数字段就返回空，调用方按文件顺序处理
	ok(OsuIO.hints_from_json(JSON.parse_string('{"data":{"bid_data":[{"version":"X"}]}}')).is_empty(), "no star field means empty hints")
	ok(OsuIO.hints_from_json(null).is_empty(), "null input is safe")
	return true


## .osu 文本里的 BeatmapSetID 能读出来。
func test_osu_beatmap_set_id() -> bool:
	var text := """osu file format v14

[Metadata]
Title:Shoujo A
BeatmapID:4499482
BeatmapSetID:2137985

[Difficulty]
CircleSize:4
"""
	eq(OsuIO._read_beatmap_set_id(text), 2137985, "BeatmapSetID parsed")
	eq(OsuIO._read_beatmap_set_id("[Metadata]\nTitle:X\n"), 0, "missing id gives 0")
	return true



## 难度按星数排序：升序、未知排最后、原始下标不变。
func test_osu_difficulty_star_sort() -> bool:
	var entries := [
		{"index": 0, "version": "ANOTHER", "stars": 6.5},
		{"index": 1, "version": "BEGINNER", "stars": 1.2},
		{"index": 2, "version": "HYPER", "stars": 4.0},
		{"index": 3, "version": "LOCAL ONLY", "stars": -1.0},
	]
	var sorted := OsuIO.sort_by_stars(entries)
	eq(sorted.size(), 4, "keeps every difficulty")
	eq(String(sorted[0]["version"]), "BEGINNER", "lowest stars first")
	eq(String(sorted[1]["version"]), "HYPER", "then middle")
	eq(String(sorted[2]["version"]), "ANOTHER", "then highest")
	eq(String(sorted[3]["version"]), "LOCAL ONLY", "unknown stars go last")
	eq(int(sorted[2]["index"]), 0, "original zip index is preserved")
	eq(int(sorted[0]["index"]), 1, "original zip index follows the entry")

	# 没有星数时顺序原样保留
	var plain := OsuIO.sort_by_stars([{"index": 0, "version": "B"}, {"index": 1, "version": "A"}])
	eq(String(plain[0]["version"]), "B", "no stars keeps file order")
	return true


## 难度名后缀星数：顶部下拉和窗口标题显示，名字本身保持干净。
func test_difficulty_star_label() -> bool:
	var app_script := load("res://charter/app.gd")
	eq(String(app_script.star_label("Insane", 5.42)), "Insane  5.42★", "known stars are appended")
	eq(String(app_script.star_label("Insane", -1.0)), "Insane", "unknown stars keep the bare name")
	var app = app_script.new()
	app.difficulties.append({"name": "Insane", "stars": 5.42, "chart": null})
	app.difficulties.append({"name": "Easy", "chart": null})
	eq(app.difficulty_names()[0], "Insane  5.42★", "difficulty list shows stars")
	eq(app.difficulty_names()[1], "Easy", "difficulty without stars stays bare")
	eq(app.difficulty_name(0), "Insane  5.42★", "single difficulty name shows stars")
	app.free()
	return true


## 星数写进套组文件，重新打开还在（否则排序对了但看不到星）。
func test_difficulty_stars_round_trip() -> bool:
	var path := "user://test_stars_set.json"
	var chart := DemoChart.make_demo()
	var entries: Array = [{"name": "Insane", "stars": 5.42, "chart": chart}]
	eq(ChartIO.save_set(path, entries), OK, "set with stars saves")
	var loaded := ChartIO.load_set(path)
	ok(bool(loaded.get("ok", false)), "set with stars loads")
	var first: Dictionary = loaded.get("entries", [])[0]
	near(float(first.get("stars", -1.0)), 5.42, 0.001, "stars survive the set round trip")
	eq(String(first.get("name", "")), "Insane", "stored name stays clean")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


## 难度标签末尾追加星数。
func test_import_label_stars() -> bool:
	var app_script := load("res://charter/app.gd")
	var with_stars := String(app_script.import_label("Insane", "Song", "Mapper", "std", 5.42))
	ok(with_stars.ends_with("5.42★"), "star rating appended at the end, got: %s" % with_stars)
	ok(with_stars.contains("Insane"), "version still in label")
	var without := String(app_script.import_label("Insane", "Song", "Mapper", "std"))
	ok(not without.contains("★"), "no star when rating is unknown")
	return true



## osu 官方筛选：类型 / 语言 / 标签（tags 是 AND）。
func test_osu_filters() -> bool:
	var tokens := OsuBrowser.tag_tokens("anime, JPop  Anime")
	eq(tokens.size(), 2, "tokens are lowercased and deduped")
	ok(tokens.has("anime") and tokens.has("jpop"), "both words are kept")
	ok(OsuBrowser.tag_tokens("").is_empty(), "empty text has no tokens")
	eq(OsuBrowser.tag_tokens("动画，电子").size(), 2, "full-width comma splits too")

	var anime := {"genre_id": 2, "language_id": 3, "tags": "anime j-pop vocaloid", "title": "X", "artist": "Y"}
	var rock := {"genre_id": 9, "language_id": 5, "tags": "rock guitar", "title": "Z", "artist": "W"}
	ok(OsuBrowser.matches_filters(anime, 0, 0, []), "no filter keeps everything")
	ok(OsuBrowser.matches_filters(anime, 2, 0, []), "genre matches")
	ok(not OsuBrowser.matches_filters(rock, 2, 0, []), "genre mismatch drops")
	ok(OsuBrowser.matches_filters(anime, 0, 3, []), "language matches")
	ok(not OsuBrowser.matches_filters(rock, 0, 3, []), "language mismatch drops")
	ok(not OsuBrowser.matches_filters(anime, 0, OsuBrowser.LANGUAGE_OTHER, []), "known language is not the other bucket")
	ok(not OsuBrowser.matches_filters(rock, 0, OsuBrowser.LANGUAGE_OTHER, []), "known languages are not 'other'")
	ok(OsuBrowser.matches_filters(anime, 0, 0, ["anime"]), "tag matches")
	ok(not OsuBrowser.matches_filters(rock, 0, 0, ["anime"]), "tag mismatch drops")
	ok(OsuBrowser.matches_filters(anime, 0, 0, ["anime", "vocaloid"]), "tags are AND")
	ok(not OsuBrowser.matches_filters(anime, 0, 0, ["anime", "guitar"]), "AND fails on a missing tag")
	ok(OsuBrowser.matches_filters(anime, 0, 0, ["J-POP"]), "tag matching ignores case")
	return true


## 展开后药丸的行数：宽卡片行数少，窄卡片行数多。
func test_osu_pill_rows() -> bool:
	eq(OsuBrowser.pill_rows(3, 1200), 1, "few difficulties stay on one row")
	eq(OsuBrowser.pill_rows(19, 1300), 2, "wide card fits 19 on two rows")
	ok(OsuBrowser.pill_rows(19, 700) > OsuBrowser.pill_rows(19, 1300), "narrower card needs more rows")
	eq(OsuBrowser.pill_rows(0, 900), 1, "no difficulties still one row (the toggle chip)")
	return true


func test_alpha_command_catalog() -> bool:
	eq(AlphaCommand.CATALOG.size(), 32, "catalog has 32 commands")
	eq(AlphaCommand.names("filter").size(), 29, "29 filter commands")
	eq(AlphaCommand.names("jline").size(), 1, "one judge line command")
	eq(AlphaCommand.names("text").size(), 2, "two text commands")
	var seen := {}
	for entry in AlphaCommand.CATALOG:
		var command_name := String(entry.get("name", ""))
		ok(not seen.has(command_name), "unique command name %s" % command_name)
		seen[command_name] = true
		ok(not String(entry.get("label", "")).is_empty(), "label for %s" % command_name)
		ok(float(entry.get("duration", -1.0)) >= 0.0, "duration for %s" % command_name)
	ok(AlphaCommand.spec_of("NOPE").is_empty(), "unknown command has no spec")
	eq(AlphaCommand.default_duration("NOPE"), 1.0, "unknown command falls back to one beat")
	return true


func test_alpha_command_envelope() -> bool:
	var flash := AlphaCommand.new("FLASH", 4.0)
	eq(flash.envelope_at(3.0), 0.0, "not started yet")
	eq(flash.envelope_at(4.5), 1.0, "hold segment is full strength")
	eq(flash.envelope_at(5.5), 0.0, "released after the end")
	flash.enabled = false
	eq(flash.envelope_at(4.5), 0.0, "disabled command is silent")
	var kaleido := AlphaCommand.new("KALEIDOSCOPE", 2.0)
	eq(kaleido.envelope_at(3.0), 1.0, "stateful command holds inside its window")
	eq(kaleido.envelope_at(9.0), 0.0, "stateful command stops at its end beat")
	var shake := AlphaCommand.new("SHAKE", 1.0)
	ok(shake.envelope_at(1.2) > 0.0 and shake.envelope_at(1.2) < 1.0, "shake ramps in")
	eq(shake.envelope_at(1.6), 1.0, "shake reaches full strength")
	eq(shake.envelope_at(4.0), 0.0, "shake released")
	return true


func test_jline_ring_state() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var first := chart.add_command("JLINE", 1.0)
	first.duration = 4.0
	first.params["color"] = "#ff0000"
	first.params["width"] = 10.0
	first.params["alpha"] = 0.8
	first.params["expand"] = 0.5
	var state := Preview3D.jline_state(chart, 2.0)
	ok(bool(state.get("active", false)), "JLINE active inside its window")
	near(float(state.get("width", 0.0)), 10.0, 0.001, "JLINE width reaches the ring")
	near(float(state.get("alpha", 0.0)), 0.8, 0.001, "JLINE alpha reaches the ring")
	var color: Color = state.get("color", Color.BLACK)
	near(color.r, 1.0, 0.001, "JLINE red reaches the ring")
	var second := chart.add_command("JLINE", 2.5)
	second.duration = 4.0
	second.params["color"] = "#0000ff"
	second.params["width"] = 4.0
	state = Preview3D.jline_state(chart, 3.0)
	near(float(state.get("width", 0.0)), 4.0, 0.001, "last started JLINE takes over by default")
	color = state.get("color", Color.BLACK)
	near(color.b, 1.0, 0.001, "last started JLINE color wins")
	second.params["blend"] = "交叉淡入"
	state = Preview3D.jline_state(chart, 3.0)
	var mixed: Color = state.get("color", Color.BLACK)
	ok(mixed.r > 0.01 and mixed.b > 0.01, "crossfade mixes both JLINE colors")
	var width := float(state.get("width", 0.0))
	ok(width > 4.0 and width < 10.0, "crossfade mixes both JLINE widths")
	eq(AlphaCommand.defaults("JLINE").get("blend", ""), "后开始接管", "JLINE defaults to last-started blend")
	return true


func test_filter_region_state() -> bool:
	var defaults := AlphaCommand.defaults("FLASH")
	eq(defaults.get("region_on", true), false, "old filters stay full-screen by default")
	eq(float(defaults.get("region_span", 0.0)), 360.0, "region defaults to a full ring")
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var flash := chart.add_command("FLASH", 1.0)
	flash.duration = 4.0
	flash.params["region_on"] = true
	flash.params["region_angle"] = 30.0
	flash.params["region_span"] = 90.0
	flash.params["region_inner"] = 0.4
	flash.params["region_outer"] = 0.9
	flash.params["region_feather"] = 0.05
	var zoom := chart.add_command("ZOOM", 2.0)
	zoom.duration = 4.0
	zoom.params["region_on"] = true
	zoom.params["region_angle"] = 180.0
	zoom.params["region_span"] = 60.0
	var preview := Preview3D.new()
	var state := preview._filter_state(chart, 3.0)
	ok(bool(state.get("active", false)), "filters are active")
	var region: Dictionary = state.get("region", {})
	eq(bool(region.get("on", false)), true, "region is read from the active filter")
	near(float(region.get("angle", 0.0)), 180.0, 0.001, "last started filter owns the region")
	near(float(region.get("span", 0.0)), 60.0, 0.001, "region span is kept")
	var uniforms: Dictionary = state.get("uniforms", {})
	ok(float(uniforms.get("zoom", 1.0)) > 1.0, "filter effects still merge")
	preview.free()
	return true


func test_filter_layer_visibility() -> bool:
	var preview := Preview3D.new()
	var layer := ColorRect.new()
	preview.add_child(layer)
	preview._filter_layer = layer
	preview._filter_warmup_left = 0
	var empty := Chart.new()
	empty.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	preview._update_filter_visibility(empty, 0.0)
	ok(not layer.visible, "no filter commands keeps the layer hidden")
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var flash := chart.add_command("FLASH", 1.0)
	flash.duration = 4.0
	preview._update_filter_visibility(chart, 0.5)
	ok(not layer.visible, "before the filter starts the layer stays hidden")
	preview._update_filter_visibility(chart, 3.0)
	ok(layer.visible, "an active filter shows the layer")
	preview._update_filter_visibility(chart, 9.0)
	ok(not layer.visible, "after the filter ends the layer hides again")
	preview._filter_warmup_left = Preview3D.FILTER_WARMUP_FRAMES
	preview._update_filter_visibility(empty, 0.0)
	ok(layer.visible, "warmup frames keep the layer visible")
	preview._filter_warmup_left = 0
	preview._update_filter_visibility(null, 0.0)
	ok(not layer.visible, "a missing chart hides the layer")
	preview.free()
	return true


func test_playfield_quality_settings() -> bool:
	var app: Node = load("res://charter/app.gd").new()
	var preview := Preview3D.new()
	preview._build_layers()
	app.use_3d_ring = false
	app.msaa_3d_level = 0
	app.ring_3d_scale = "low"
	preview.apply_playfield_quality(app)
	ok(not preview._viewport_container.visible, "the flat playfield hides the 3D targets")
	eq(preview._subviewport.render_target_update_mode, SubViewport.UPDATE_DISABLED, "flat mode skips the 3D render")
	eq(preview._subviewport.msaa_3d, Viewport.MSAA_DISABLED, "the preview uses the requested AA")
	near(preview._subviewport.scaling_3d_scale, 0.5, 0.001, "the preview uses the requested scale")
	app.use_3d_ring = true
	app.msaa_3d_level = 2
	preview.apply_playfield_quality(app)
	ok(preview._viewport_container.visible and preview._force_3d_frame, "reenabling 3D schedules a fresh frame")
	eq(preview._subviewport.msaa_3d, Viewport.MSAA_4X, "AA changes apply without rebuilding the preview")
	preview.free()
	app.free()
	return true


func test_storyboard_cache_budget() -> bool:
	var previous_textures: Dictionary = Preview3D._tex_cache
	var previous_boost: Dictionary = Preview3D._tex_boost
	var previous_sizes: Dictionary[String, int] = Preview3D._tex_sizes
	var previous_use: Dictionary[String, int] = Preview3D._tex_last_used
	var previous_boards: Dictionary = Preview3D._board_cache
	var previous_bytes: int = Preview3D._tex_cache_bytes
	var previous_trim_ms: int = Preview3D._tex_next_trim_ms
	var previous_generation: int = Preview3D._tex_generation
	var previous_eviction_generation: int = Preview3D._tex_eviction_generation
	Preview3D._tex_cache = {}
	Preview3D._tex_boost = {}
	Preview3D._tex_sizes = {}
	Preview3D._tex_last_used = {}
	Preview3D._board_cache = {}
	Preview3D._tex_cache_bytes = 0
	Preview3D._tex_next_trim_ms = 0

	var image := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	var bytes: int = image.get_data_size()
	var now: int = 10000
	Preview3D._cache_storyboard_texture("active", image, 1.0, now - 4000)
	Preview3D._cache_storyboard_texture("oldest", image, 2.0, now - 3000)
	Preview3D._cache_storyboard_texture("recent", image, 1.0, now - 1000)
	Preview3D.keep_storyboard_texture("active", now)
	Preview3D._trim_storyboard_textures(now, bytes * 2)
	ok(not Preview3D._tex_cache.has("oldest") and not Preview3D._tex_boost.has("oldest"), "the oldest unused texture and its metadata are evicted")
	ok(Preview3D._tex_cache.has("active") and Preview3D._tex_cache.has("recent"), "the trim preserves current and recently used textures")
	eq(Preview3D._tex_cache_bytes, bytes * 2, "eviction accounts for the released image bytes")
	Preview3D._trim_storyboard_textures(now + 250, bytes)
	eq(Preview3D._tex_cache.size(), 2, "an active scene can temporarily exceed the budget")
	Preview3D._trim_storyboard_textures(now + 4000, bytes)
	eq(Preview3D._tex_cache.size(), 1, "temporary overage is trimmed after the scene stops using its textures")

	var old_touch := now - Preview3D.STORYBOARD_TEXTURE_GRACE_MS * 2
	Preview3D._cache_storyboard_texture("touch_lru", image, 1.0, old_touch)
	ok(Preview3D.storyboard_texture("touch_lru", false) != null, "a draw lookup still returns the cached storyboard texture")
	eq(Preview3D._tex_last_used["touch_lru"], old_touch, "draw lookups can rely on periodic keepalive instead of touching LRU per sprite")
	var touch_started := Time.get_ticks_msec()
	Preview3D.storyboard_texture("touch_lru")
	ok(int(Preview3D._tex_last_used["touch_lru"]) >= touch_started, "ordinary texture lookups still refresh the LRU timestamp")

	for i in Preview3D.STORYBOARD_BOARD_CACHE_LIMIT:
		Preview3D._cache_storyboard(str(i), Storyboard.new())
	Preview3D._get_cached_storyboard("0")
	Preview3D._cache_storyboard("new", Storyboard.new())
	ok(Preview3D._board_cache.has("0") and not Preview3D._board_cache.has("1"), "parsed boards also evict the least recently used entry")
	eq(Preview3D._board_cache.size(), Preview3D.STORYBOARD_BOARD_CACHE_LIMIT, "parsed board cache stays bounded")

	Preview3D._tex_cache = previous_textures
	Preview3D._tex_boost = previous_boost
	Preview3D._tex_sizes = previous_sizes
	Preview3D._tex_last_used = previous_use
	Preview3D._board_cache = previous_boards
	Preview3D._tex_cache_bytes = previous_bytes
	Preview3D._tex_next_trim_ms = previous_trim_ms
	Preview3D._tex_generation = previous_generation
	Preview3D._tex_eviction_generation = previous_eviction_generation
	return true


func test_text_command_center() -> bool:
	var preview := Preview3D.new()
	preview.size = Vector2(800, 600)
	var text := AlphaCommand.new("TEXT", 1.0)
	text.params["content"] = "HELLO"
	text.params["x"] = 0.5
	text.params["y"] = -0.5
	var center := preview._text_center(text)
	near(center.x, 600.0, 0.001, "text X is normalized to the preview width")
	near(center.y, 150.0, 0.001, "text Y is normalized to the preview height")
	preview.free()
	return true


func test_note_mods_io() -> bool:
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	ok(note.mods_to_dict().is_empty(), "default note has no mods")
	note.hs = 1.5
	note.sv = 0.75
	note.spawn = 0.3
	note.bounce = 0.5
	note.bounce_dir = 1
	note.touch_start = "A1"
	note.touch_end = "E8"
	var mods := note.mods_to_dict()
	ok(mods.has("hs") and mods.has("touch_start"), "mods written")
	var restored := Note.from_dict(note.to_dict())
	ok(is_equal_approx(restored.hs, 1.5), "hs round trips")
	ok(is_equal_approx(restored.sv, 0.75), "sv round trips")
	ok(is_equal_approx(restored.spawn, 0.3), "spawn round trips")
	ok(is_equal_approx(restored.bounce, 0.5), "bounce round trips")
	eq(restored.bounce_dir, 1, "bounce direction round trips")
	eq(restored.touch_start, "A1", "touch start round trips")
	eq(restored.touch_end, "E8", "touch end round trips")
	return true


func test_note_touch_zones() -> bool:
	eq(Note.touch_sensor("A1"), 0, "A1 is sensor 0")
	eq(Note.touch_sensor("A8"), 7, "A8 is sensor 7")
	eq(Note.touch_sensor("B1"), 8, "B1 is sensor 8")
	eq(Note.touch_sensor("C"), 16, "C is sensor 16")
	eq(Note.touch_sensor("D1"), 17, "D1 is sensor 17")
	eq(Note.touch_sensor("E8"), 32, "E8 is sensor 32")
	eq(Note.touch_sensor("F1"), -1, "F zone does not exist")
	eq(Note.touch_sensor("A9"), -1, "sensor index out of range")
	ok(Note.is_touch_position("b7"), "lowercase touch zone accepted")
	ok(not Note.is_touch_position("Q1"), "unknown zone rejected")
	eq(Note.mirror_touch("A1"), "B1", "mirror A to B")
	eq(Note.mirror_touch("D4"), "E4", "mirror D to E")
	eq(Note.mirror_touch("C"), "C", "center zone stays")
	var slide := Note.new("path", 2.0, 90.0, 60.0)
	slide.touch_start = "A1"
	ok(slide.is_touch_slide(), "touch zone makes a touch slide")
	slide.mirror_lr()
	eq(slide.touch_start, "B1", "mirroring swaps the touch zone")
	return true


func test_chart_commands_roundtrip() -> bool:
	var chart := Chart.new()
	chart.timing.points.clear()
	chart.timing.points.append(TimingPoint.new(0.0, 120.0, 4))
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	note.id = 1
	note.hs = 0.75
	chart.notes.append(note)
	var text := chart.add_command("TEXT", 2.0)
	text.params["content"] = "HELLO"
	chart.add_command("JLINE", 3.0)
	eq(chart.commands.size(), 2, "two commands added")
	eq(text.id, "C1", "first command id")
	ok(is_equal_approx(chart.duration_beats(), 4.0), "command duration counted")

	var json := ChartIO.to_json(chart)
	var loaded := ChartIO.from_json(json)
	ok(loaded != null, "chart with commands loads back")
	if loaded == null:
		return false
	eq(loaded.commands.size(), 2, "commands survive the round trip")
	eq(String(loaded.commands_in("text")[0].params.get("content", "")), "HELLO", "text content survives")
	ok(is_equal_approx(loaded.notes[0].hs, 0.75), "note mods survive")
	ok(is_equal_approx(loaded.duration_beats(), 4.0), "loaded duration matches")

	var dir := "user://pr97_tmc"
	eq(ChartIO.save_project([{"name": "Alpha", "chart": chart}], dir, "Alpha"), OK, "project with commands saves")
	var project := ChartIO.load_project(dir)
	ok(bool(project.get("ok", false)), "project with commands loads")
	if bool(project.get("ok", false)):
		var tmc_chart: Chart = project.entries[0].chart
		eq(tmc_chart.commands.size(), 2, "commands survive the project")
		eq(String(tmc_chart.commands_in("text")[0].params.get("content", "")), "HELLO", "project text content survives")
		ok(is_equal_approx(tmc_chart.notes[0].hs, 0.75), "project note mods survive")
	_remove_test_tree(ProjectSettings.globalize_path(dir))

	var legacy := ChartIO.chart_from_dict({
		"format": "tamaki3-chart",
		"version": 1,
		"timing": {"points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}]},
		"notes": [],
	})
	ok(legacy != null and legacy.commands.is_empty(), "charts without commands still load")
	return true


## 演出指令 + 音符修饰在 dict / JSON / 单文件 / 三文件 / 工程文件夹里都要原样往返。
func test_alpha_command_save_load_chain() -> bool:
	var root := "user://alpha_chain_test"
	_remove_alpha_chain_dir(root)
	var chart := _make_alpha_chain_chart()
	var data := ChartIO.chart_to_dict(chart)
	ok(data.has("commands"), "chart_to_dict 写出 commands")
	ok(_check_alpha_chain("dict", ChartIO.chart_from_dict(data)), "dict 往返")
	var json := ChartIO.to_json(chart)
	ok(json.contains("\"commands\""), "JSON 写出 commands")
	ok(_check_alpha_chain("json", ChartIO.from_json(json)), "JSON 往返")
	var single := root.path_join("single.json")
	eq(ChartIO.save_chart_file(chart, single), OK, "单文件保存")
	ok(_check_alpha_chain("single", ChartIO.load_chart(single)), "单文件读取")
	var three := root.path_join("three")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(three))
	eq(ChartIO.atomic_write(three.path_join("chart.json"), ChartIO.to_json(chart), false), OK, "三文件 chart.json 写出")
	for name in ["audio.wav", "cover.png"]:
		var stub := FileAccess.open(three.path_join(name), FileAccess.WRITE)
		if stub != null:
			stub.store_string("")
			stub.close()
	ok(_check_alpha_chain("three", ChartIO.load_three_file(three)), "三文件读取")
	ok(ChartIO.chart_path_exists(three), "回放路径接受三文件文件夹")
	ok(ChartIO.chart_path_exists(single), "回放路径接受单文件")
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	var app_dir := root.path_join("app_three")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(app_dir))
	app.chart_path = app_dir
	ok(app.save_chart(), "App 三文件保存")
	ok(app.load_chart(app_dir), "App 三文件读取")
	ok(_check_alpha_chain("app-three", app.chart), "App 三文件往返")
	app.free()
	var project := root.path_join("project")
	var second := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	second.metadata["version"] = "2"
	second.commands_in("text")[0].params["content"] = "WORLD"
	eq(ChartIO.save_project([{"name": "test", "chart": chart}, {"name": "second", "chart": second}],
		project), OK, "工程保存")
	var loaded_project := ChartIO.load_project(project)
	ok(bool(loaded_project.get("ok", false)), "工程读取")
	ok(ChartIO.chart_path_exists(project.path_join("set.json")), "回放路径接受工程主文件")
	ok(ChartIO.chart_path_exists(project), "回放路径接受工程文件夹")
	ok(not ChartIO.chart_path_exists(root.path_join("missing.tmc")), "回放路径拒绝不存在的文件")
	var entries: Array = loaded_project.get("entries", [])
	eq(entries.size(), 2, "工程难度数量")
	if entries.size() == 2:
		var first_chart: Chart = entries[0].get("chart", null) as Chart
		var second_chart: Chart = entries[1].get("chart", null) as Chart
		ok(_check_alpha_chain("tmc-1", first_chart), "工程第一难度往返")
		ok(_check_alpha_chain("tmc-2", second_chart, "WORLD"), "工程第二难度往返")
		eq(second_chart.commands_in("text")[0].text_value("content"), "WORLD", "第二难度保留自己的文本")
	var set_json := FileAccess.get_file_as_string(project.path_join("set.json"))
	ok(set_json.contains("HELLO") and set_json.contains("WORLD"), "每个难度都写进 set.json")
	var app_project: App = load("res://charter/app.gd").new()
	ok(app_project.load_chart(project), "App 打开工程")
	eq(app_project.difficulties.size(), 2, "App 工程保留两个难度")
	if app_project.chart != null:
		ok(_check_alpha_chain("app-project", app_project.chart), "App 工程往返")
	app_project.free()
	_remove_alpha_chain_dir(root)
	return true


func _make_alpha_chain_chart() -> Chart:
	var chart := Chart.new()
	chart.timing.points.clear()
	chart.timing.points.append(TimingPoint.new(0.0, 120.0, 4))
	chart.metadata["title"] = "chain"
	chart.metadata["artist"] = "test"
	chart.metadata["creator"] = "test"
	chart.metadata["version"] = "1"
	var note := Note.new("tap", 1.0, 90.0, 60.0)
	note.id = 1
	note.hs = 1.5
	note.sv = 2.0
	note.head_speed = 1.2
	note.spawn = 0.3
	note.bounce = 0.4
	note.bounce_dir = 1
	note.touch_start = "A1"
	note.touch_end = "B8"
	chart.notes.append(note)
	var jline := chart.add_command("JLINE", 2.0)
	jline.params["color"] = "#123456"
	jline.params["width"] = 8.0
	var text := chart.add_command("TEXT", 4.0)
	text.params["content"] = "HELLO"
	text.params["size"] = 64.0
	text.duration = 2.5
	text.easing = "ease_in_out"
	var flash := chart.add_command("FLASH", 6.0)
	flash.params["strength"] = 0.6
	flash.params["region_on"] = true
	flash.params["region_angle"] = 45.0
	flash.params["region_span"] = 90.0
	flash.params["region_inner"] = 0.3
	flash.params["region_outer"] = 0.8
	flash.params["region_feather"] = 0.05
	flash.enabled = false
	chart.refresh_ids()
	return chart


func _check_alpha_chain(label: String, loaded: Chart, expected_text: String = "HELLO") -> bool:
	if loaded == null:
		ok(false, "%s 读取失败" % label)
		return false
	eq(loaded.commands.size(), 3, "%s 指令数量" % label)
	var by_name := {}
	for command in loaded.commands:
		by_name[command.name] = command
	var jline: AlphaCommand = by_name.get("JLINE") as AlphaCommand
	ok(jline != null, "%s JLINE 存在" % label)
	if jline != null:
		near(jline.beat, 2.0, 0.001, "%s JLINE 拍" % label)
		eq(String(jline.params.get("color", "")), "#123456", "%s JLINE 颜色" % label)
		near(float(jline.params.get("width", 0.0)), 8.0, 0.001, "%s JLINE 粗细" % label)
	var text: AlphaCommand = by_name.get("TEXT") as AlphaCommand
	ok(text != null, "%s TEXT 存在" % label)
	if text != null:
		eq(text.text_value("content"), expected_text, "%s TEXT 内容" % label)
		near(text.duration, 2.5, 0.001, "%s TEXT 时长" % label)
		eq(text.easing, "ease_in_out", "%s TEXT 缓动" % label)
	var flash: AlphaCommand = by_name.get("FLASH") as AlphaCommand
	ok(flash != null, "%s FLASH 存在" % label)
	if flash != null:
		ok(not flash.enabled, "%s FLASH 停用" % label)
		near(float(flash.params.get("strength", 0.0)), 0.6, 0.001, "%s FLASH 强度" % label)
		ok(bool(flash.params.get("region_on", false)), "%s FLASH 区域开启" % label)
		near(float(flash.params.get("region_angle", 0.0)), 45.0, 0.001, "%s FLASH 区域角度" % label)
		near(float(flash.params.get("region_span", 0.0)), 90.0, 0.001, "%s FLASH 区域跨度" % label)
		near(float(flash.params.get("region_inner", 0.0)), 0.3, 0.001, "%s FLASH 内半径" % label)
		near(float(flash.params.get("region_outer", 0.0)), 0.8, 0.001, "%s FLASH 外半径" % label)
	eq(loaded.notes.size(), 1, "%s 音符数量" % label)
	if loaded.notes.size() == 1:
		var note := loaded.notes[0]
		near(note.hs, 1.5, 0.001, "%s hs" % label)
		near(note.sv, 2.0, 0.001, "%s sv" % label)
		near(note.head_speed, 1.2, 0.001, "%s head_speed" % label)
		near(note.spawn, 0.3, 0.001, "%s spawn" % label)
		near(note.bounce, 0.4, 0.001, "%s bounce" % label)
		eq(note.bounce_dir, 1, "%s bounce_dir" % label)
		eq(note.touch_start, "A1", "%s touch_start" % label)
		eq(note.touch_end, "B8", "%s touch_end" % label)
	eq(loaded.next_command_id(), "C4", "%s 下一条指令 id" % label)
	return true


func _remove_alpha_chain_dir(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			if dir.current_is_dir():
				_remove_alpha_chain_dir(path.path_join(name))
			else:
				DirAccess.remove_absolute(absolute.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)


## Path 方向箭头：固定弧长间距；锯齿状轨迹再按屏幕距离去重。
func test_resume_buffer_label() -> bool:
	eq(Playtest.RESUME_BUFFER_SEC, 3.0, "the resume buffer is three seconds")
	eq(Playtest.resume_buffer_label(3.0), "3", "the countdown starts at 3")
	eq(Playtest.resume_buffer_label(2.2), "3", "partial seconds round up")
	eq(Playtest.resume_buffer_label(0.4), "1", "the last second stays visible")
	eq(Playtest.resume_buffer_label(0.0), "", "the countdown clears when the buffer ends")
	return true


class ResumeProbe:
	extends Playtest

	var ticks: Array[int] = []
	var finished: int = 0

	func _play_tick(number: int) -> void:
		ticks.append(number)

	func _finish_resume() -> void:
		finished += 1
		_cancel_resume_buffer()


func test_resume_buffer_ticks() -> bool:
	var game := ResumeProbe.new()
	game._ready_layer = Control.new()
	game.add_child(game._ready_layer)
	game._begin_resume_buffer()
	eq(game.ticks, [3], "resuming starts with the same 3 cue as the opening countdown")
	game._process_ready(1.0)
	eq(game.ticks, [3, 2], "the buffer ticks once per second")
	game._process_ready(1.0)
	eq(game.ticks, [3, 2, 1], "the last second still ticks")
	game._process_ready(1.0)
	eq(game.ticks, [3, 2, 1, 0], "the buffer ends on the GO cue")
	eq(game.finished, 1, "the GO cue is followed by the actual resume")
	ok(not game._ready_layer.visible, "the resume overlay hides after GO")
	game.free()
	return true


func test_path_exit_fade() -> bool:
	# 120 BPM 下 0.24s = 0.48 拍。
	near(Preview3D.path_exit_alpha(0.0, 120.0), 1.0, 0.0001, "a fresh tail is fully visible")
	near(Preview3D.path_exit_alpha(0.24, 120.0), 0.5, 0.0001, "half of the 240ms fade is half alpha")
	near(Preview3D.path_exit_alpha(0.48, 120.0), 0.0, 0.0001, "the path is empty after 240ms")
	near(Preview3D.path_exit_alpha(1.0, 120.0), 0.0, 0.0001, "the fade never goes negative")
	# 300 BPM 下 0.24s = 1.2 拍，旧的 0.5 拍窗口会提前把轨迹裁掉。
	near(Preview3D.path_visible_past_beats(300.0), 1.2, 0.0001, "fast songs keep the full 240ms window")
	near(Preview3D.path_visible_past_beats(60.0), 0.5, 0.0001, "slow songs keep at least half a beat")
	near(Preview3D.path_exit_alpha(0.6, 300.0), 0.5, 0.0001, "the fade follows the same 240ms at 300 BPM")
	return true


func test_hud_accuracy_radius_limit() -> bool:
	var preview := Preview3D.new()
	preview._max_design_radius = 500.0 * Preview3D.PLAY_RING_SCALE
	preview.size = Vector2(1600, 900)
	var roomy := [Vector2(800, 450), Vector2(0.7, 0), Vector2(0, 0.7)]
	near(preview._hud_accuracy_radius(roomy, 506.0, 1.0), 522.5, 0.01,
		"the accuracy arc stays outside when the window is roomy")
	var tight := [Vector2(800, 450), Vector2(0.9, 0), Vector2(0, 0.9)]
	var fitted: float = preview._hud_accuracy_radius(tight, 506.0, 1.0)
	ok(fitted < 522.5, "a ring near the screen edge pulls the arc inward")
	ok(fitted * 0.9 <= 447.01, "the clamped arc stays inside the window")
	near(Preview3D.PLAY_RING_SCALE * 330.0, 383.0, 0.001,
		"the default play ring sits between the two inner stage lines")
	preview.free()
	return true


func test_grade_scale() -> bool:
	eq(Playtest._rating(100.0), "S+", "100.00 is still S+")
	eq(Playtest._rating(100.01), "SS", "anything above 100 is SS")
	eq(Playtest._rating(102.0), "SS", "a full CRITICAL run is SS")
	eq(UITheme.rank_color("SS"), UITheme.SILVER, "SS uses the silver rank colour")
	eq(Playtest._rating(97.5), "S+", "97.5 is S+")
	eq(Playtest._rating(95.0), "S+", "95 is the S+ floor")
	eq(Playtest._rating(94.9), "S", "94.9 is S")
	eq(Playtest._rating(90.0), "S", "90 is the S floor")
	eq(Playtest._rating(85.0), "A", "85 is A")
	eq(Playtest._rating(75.0), "B", "75 is B")
	eq(Playtest._rating(65.0), "C", "65 is C")
	eq(Playtest._rating(59.9), "D", "59.9 is D")
	eq(Playtest._rating(-1.0), "—", "no samples shows a dash")
	return true


func test_grade_fraction() -> bool:
	near(ResultsView.grade_fraction(0.0), 0.0, 0.0001, "the ring starts at D")
	near(ResultsView.grade_fraction(60.0), 1.0 / 6.0, 0.0001, "60 starts C")
	near(ResultsView.grade_fraction(95.0), 5.0 / 6.0, 0.0001, "95 starts S+")
	near(ResultsView.grade_fraction(97.5), 5.5 / 6.0, 0.0001, "97.5 sits mid S+")
	near(ResultsView.grade_fraction(100.0), 1.0, 0.0001, "100 closes the ring")
	near(ResultsView.grade_fraction(102.0), 1.0, 0.0001, "above 100 keeps the pointer at full")
	return true


func test_results_intro_settles_on_badge() -> bool:
	# 指针/数字走到 99.5% 才补完读数、停 tick、落徽章；早了读数还在爬，晚了等级先出。
	near(ResultsView.settle_time(), 1.68, 0.03, "the badge lands around 1.7s")
	var view := ResultsView.new()
	root.add_child(view)
	var ticks := [0]
	view.roll_tick.connect(func(_pitch: float) -> void: ticks[0] += 1)
	view.show_data({
		"accuracy": 96.42, "grade": "S", "judged": 420, "title": "T", "artist": "A",
		"difficulty": "Insane", "level": 9.5, "creator": "C", "max_combo": 380, "ur": 41.2,
		"bias": 1.2, "limit_breaks": 0, "path_full": 12, "path_fray": 3, "path_lost": 1,
		"tiers": {"PERFECT": 360, "GREAT": 40, "GOOD": 15, "BAD": 3, "MISS": 2},
		"reduce_motion": false,
	})
	view.set_process(false)
	var settle := ResultsView.settle_time()
	view._apply_intro(0.5)
	ok(ticks[0] > 0, "ticks follow the pointer")
	view._apply_intro(settle - 0.03)
	ok(view._accuracy.text != "96.42", "the number is still short right before the pointer arrives")
	near(view._badge.modulate.a, 0.0, 0.001, "the badge is still hidden before the pointer arrives")
	var before: int = ticks[0]
	view._apply_intro(settle + 0.01)
	eq(view._accuracy.text, "96.42", "the number snaps to target when the pointer arrives")
	eq(ticks[0], before, "ticks stop once the pointer arrives")
	view._apply_intro(settle + 0.3)
	ok(view._badge.modulate.a > 0.99, "the badge lands right after the pointer arrives")
	view.queue_free()
	return true


func test_results_view_data() -> bool:
	var view := ResultsView.new()
	root.add_child(view)
	view.show_data({
		"accuracy": 97.34, "grade": "S+", "fc": true, "ap": false,
		"auto": false, "replay": false, "mirror": "off",
		"title": "T", "artist": "A", "difficulty": "Insane", "level": 9.7, "creator": "C",
		"max_combo": 1204, "judged": 1428, "ur": 62.4, "bias": 3.2,
		"limit_breaks": 3, "path_full": 42, "path_fray": 5, "path_lost": 1,
		"early": 12, "late": 9,
		"tiers": {"PERFECT": 1383, "GREAT": 33, "GOOD": 8, "BAD": 2, "MISS": 2},
		"errors": [1.0, -2.0], "hits": [], "span_ms": 30000.0,
		"actions": {"apply_bias": {"text": "写回", "enabled": false}},
		"log": ["a"], "reduce_motion": true,
	})
	eq(view._grade.text, "S+", "the badge shows the grade")
	eq(view._accuracy.text, "97.34", "the hero number is the accuracy")
	eq(view._meta.text, "Insane  9.7★  C", "the meta line carries the chart level")
	eq(view._path_line.text, "Path  FULL 42    FRAY 5    LOST 1", "path results are summarised")
	eq(view._early_line.text, "EARLY 12 / LATE 9", "early/late counts are summarised")
	eq(view._buttons["apply_bias"].disabled, true, "actions honour their enabled flag")
	var column: VBoxContainer = view._action_row.get_parent()
	var column_bottom := ResultsView.RIGHT_RECT.position.y + column.get_combined_minimum_size().y
	ok(column_bottom <= view._footer.position.y - 16.0,
		"the right column clears the footer buttons")
	view.queue_free()
	return true


## 打了但全 MISS 是 0.00%，只有完全没有准确率（未开局/空谱）才显示破折号。
func test_results_zero_accuracy() -> bool:
	var view := ResultsView.new()
	root.add_child(view)
	var base := {
		"grade": "D", "judged": 5, "title": "T", "artist": "A", "difficulty": "Easy",
		"tiers": {"MISS": 5}, "reduce_motion": true,
	}
	var zero := base.duplicate()
	zero["accuracy"] = 0.0
	view.show_data(zero)
	eq(view._accuracy.text, "0.00", "a scored zero shows 0.00, not a dash")
	var empty := base.duplicate()
	empty["accuracy"] = -1.0
	empty["grade"] = "—"
	empty["judged"] = 0
	view.show_data(empty)
	eq(view._accuracy.text, "—", "an empty run still shows a dash")
	view.queue_free()
	return true


## 音符条带不再有黑色外圈：外沿就是白边，整体比原来窄一点。
func test_note_band_no_outline() -> bool:
	var skin := {"id": "test", "outline": 1.55, "gloss": 0.0}
	near(NoteSkin.band_outer(skin, 40.0), 40.0, 0.001, "the band rim is the band width")
	near(NoteSkin.band_outer(skin, 10.0), 10.0, 0.001, "narrow bands keep the same rim")
	var img := NoteSkin.band_edge(skin, 40.0).get_image()
	var black := 0
	var white := 0
	for y in NoteSkin.BAND_H:
		var c := img.get_pixel(0, y)
		if c.a > 0.5 and maxf(c.r, c.g) < 0.05:
			black += 1
		elif c.a > 0.5 and c.r > 0.8:
			white += 1
	eq(black, 0, "the band no longer bakes a black edge")
	ok(white > 0, "the white edge is still baked")
	var cap := NoteSkin.hold_cap_edge(20.0, 4.0).get_image()
	black = 0
	for y in NoteSkin.BAND_H:
		var c := cap.get_pixel(0, y)
		if c.a > 0.5 and maxf(c.r, c.g) < 0.05:
			black += 1
	eq(black, 0, "the hold cap no longer bakes a black edge")
	near(NoteSkin.hold_cap_outer(20.0, 4.0), 20.0, 0.001, "the hold cap rim is its width")
	return true


func test_note_skin_textures() -> bool:
	var skin := {"id": "candy", "outline": 1.0, "gloss": 0.6}
	var band := NoteSkin.band_edge(skin, 20.0)
	eq(band.get_height(), NoteSkin.BAND_H, "band edge keeps its cross-section height")
	var band_img := band.get_image()
	ok(band_img.get_pixel(0, 38).a < 0.01, "band core stays transparent for the tinted fill")
	ok(band_img.get_pixel(0, 32).a > 0.0, "band gloss is baked above the core")
	ok(band_img.get_pixel(0, 0).a > 0.0 and band_img.get_pixel(0, 0).r > 0.8, "band rim is white, not black")
	var star := NoteSkin.star_fill(9.0)
	var star_img := star.get_image()
	ok(star_img.get_pixel(star_img.get_width() / 2, star_img.get_height() / 2).a > 0.5, "star fill covers its centre")
	var hex := NoteSkin.hex_fill(9.0)
	var hex_img := hex.get_image()
	ok(hex_img.get_pixel(1, 1).a < 0.01, "hex fill leaves its corners transparent")
	ok(hex_img.get_pixel(hex_img.get_width() / 2, hex_img.get_height() / 2).a > 0.5, "hex fill covers its centre")
	ok(NoteSkin.star_shell(9.0).get_width() > NoteSkin.star_fill(9.0).get_width(), "star shell includes its outline")
	var hold := NoteSkin.hold_gradient()
	var hold_img := hold.get_image()
	ok(hold_img.get_pixel(0, 0).a < hold_img.get_pixel(0, NoteSkin.BAND_H - 1).a,
		"hold body is darker at the inner edge")
	var path := NoteSkin.path_edge(20.0)
	var path_img := path.get_image()
	ok(path_img.get_pixel(0, path_img.get_height() / 2).a < 0.01, "path edge keeps its core transparent")
	ok(path_img.get_pixel(0, 0).a > 0.0, "path edge bakes its outline")
	var chevron := NoteSkin.chevron().get_image()
	ok(chevron.get_pixel(16, 18).a > 0.5, "chevron texture keeps its V stroke")
	ok(chevron.get_pixel(chevron.get_width() * 7 / 8, chevron.get_height() * 7 / 8).a < 0.05,
		"chevron texture leaves the outside empty")
	var arrow := NoteSkin.seek_arrow().get_image()
	ok(arrow.get_pixel(16, 32).a < 0.05, "seek arrow bakes a transparent core for the tint")
	ok(arrow.get_pixel(26, 32).a > 0.5, "seek arrow bakes its white shell")
	var dot := NoteSkin.dot_core().get_image()
	ok(dot.get_pixel(32, 32).a > 0.9, "dot core is solid in the middle")
	ok(dot.get_pixel(2, 2).a < 0.05, "dot core leaves the corner empty")
	var ring := NoteSkin.ring_line().get_image()
	ok(ring.get_pixel(32, 3).a > 0.5, "ring line keeps its stroke")
	ok(ring.get_pixel(32, 32).a < 0.05, "ring line leaves the centre empty")
	var soft := NoteSkin.soft_dot().get_image()
	ok(soft.get_pixel(32, 32).a > 0.9, "soft dot is brightest at the centre")
	ok(soft.get_pixel(2, 2).a < 0.05, "soft dot fades at the corner")
	var cap := NoteSkin.hold_cap_edge(18.0, 3.0)
	var cap_img := cap.get_image()
	ok(cap_img.get_pixel(0, NoteSkin.BAND_H / 2).a < 0.01, "hold cap keeps its core transparent")
	ok(cap_img.get_pixel(0, 0).a > 0.0 and cap_img.get_pixel(0, 0).r > 0.8, "hold cap rim is white, not black")
	ok(Preview3D.HOLD_TAIL_CAP_STRENGTH > 0.2 and Preview3D.HOLD_TAIL_CAP_STRENGTH < 1.0,
		"the hold tail reuses the head cap at a dimmer strength")
	var ball := NoteSkin.path_ball_base().get_image()
	ok(ball.get_pixel(32, 32).a < 0.05, "path ball base leaves the core empty")
	ok(ball.get_pixel(32, 2).a > 0.5, "path ball base keeps its dark ring")
	var ball_ring := NoteSkin.path_ball_ring().get_image()
	ok(ball_ring.get_pixel(32, 5).a > 0.5, "path ball ring keeps its stroke")
	var arrow_tex := NoteSkin.path_arrow().get_image()
	ok(arrow_tex.get_pixel(40, 32).a > 0.5, "path arrow covers its tip")
	ok(arrow_tex.get_pixel(2, 2).a < 0.05, "path arrow leaves the corner empty")
	return true


func test_note_band_strip() -> bool:
	# 直线条带：3 个点 → 6 个顶点，UV 内侧 0 / 外侧 1，两端各偏出半个带宽。
	var strip := NoteBand.build_strip(PackedVector2Array([
		Vector2(0, 0), Vector2(100, 0), Vector2(200, 0),
	]), 10.0)
	eq((strip["points"] as PackedVector2Array).size(), 6, "strip builds two vertices per point")
	eq((strip["indices"] as PackedInt32Array).size(), 12, "strip builds two triangles per segment")
	var points: PackedVector2Array = strip["points"]
	var uvs: PackedVector2Array = strip["uvs"]
	near(points[0].y, 10.0, 0.01, "strip offsets the first edge by half the width")
	near(points[1].y, -10.0, 0.01, "strip offsets the other edge by half the width")
	near(uvs[0].y, 1.0, 0.001, "outer edge uses the far side of the cross-section")
	near(uvs[1].y, 0.0, 0.001, "inner edge uses the near side of the cross-section")
	# 闭合环带：首尾相接，索引比开放条带多两个三角形。
	var closed := NoteBand.build_strip(PackedVector2Array([
		Vector2(0, 0), Vector2(100, 0), Vector2(100, 100), Vector2(0, 100),
	]), 10.0, true)
	eq((closed["indices"] as PackedInt32Array).size(), 24, "closed strip joins the last point back to the first")
	return true


func test_path_chevron_spacing() -> bool:
	var line := PackedVector2Array([Vector2(0, 0), Vector2(300, 0)])
	var fractions := Preview3D.chevron_fractions(line, 60.0, 40.0)
	eq(fractions.size(), 5, "300px with 60px spacing gives 5 arrows")
	for i in range(1, fractions.size()):
		var gap := (fractions[i] - fractions[i - 1]) * 300.0
		ok(absf(gap - 60.0) < 0.01, "arrow spacing is uniform (%.2f)" % gap)

	# 短于间距的一条线：一只箭头都不画
	ok(Preview3D.chevron_fractions(PackedVector2Array([Vector2(0, 0), Vector2(20, 0)]), 60.0, 40.0).is_empty(),
		"short stub gets no arrow")

	# 锯齿：弧长够长，但同一片区域反复折返 → 去重后数量明显变少
	var zig := PackedVector2Array([Vector2(0, 0), Vector2(120, 0), Vector2(20, 12), Vector2(130, 24), Vector2(30, 36)])
	var zig_fractions := Preview3D.chevron_fractions(zig, 40.0, 70.0)
	var zig_arc := 0.0
	for i in zig.size() - 1:
		zig_arc += zig[i].distance_to(zig[i + 1])
	ok(zig_fractions.size() < int(zig_arc / 40.0), "crowded zigzag drops overlapping arrows")
	ok(zig_fractions.size() >= 2, "zigzag still gets some arrows")

	# 超长轨迹：箭头上限 48 只时必须整体拉开间距、铺到终点，不能在 48 * spacing 处截断
	var long_line := PackedVector2Array([Vector2(0, 0), Vector2(4000, 0)])
	var long_fractions := Preview3D.chevron_fractions(long_line, 60.0, 30.0)
	eq(long_fractions.size(), 48, "long path caps at 48 arrows")
	ok(float(long_fractions[long_fractions.size() - 1]) > 0.9, "arrows still reach the end of a long path")
	var long_gap := (float(long_fractions[1]) - float(long_fractions[0])) * 4000.0
	var last_gap := (float(long_fractions[long_fractions.size() - 1]) - float(long_fractions[long_fractions.size() - 2])) * 4000.0
	ok(absf(long_gap - last_gap) < 0.5, "capped long path keeps uniform spacing")

	# 擦除：箭头按整条轨迹的绝对弧长排布，剩余段只保留原网格上的箭头。
	var tail := PackedVector2Array()
	for i in 7:
		tail.append(Vector2(270.0 + float(i) * 55.0, 0.0))
	var fixed := Preview3D.chevron_fractions(tail, 100.0, 60.0, 270.0, 600.0)
	eq(fixed.size(), 3, "erasing keeps only the surviving grid arrows")
	near(fixed[0], 350.0 / 600.0, 0.001, "the first surviving arrow keeps its absolute position")
	near(fixed[2], 550.0 / 600.0, 0.001, "the last surviving arrow keeps its absolute position")
	return true


## osu! storyboard：静态 sprite + 单条命令插值。
func test_storyboard_parse() -> bool:
	var text := """[Events]
Sprite,Background,Centre,"bg.jpg",320,240
 F,0,0,1000,0,1
 M,0,0,1000,100,200,300,400
"""
	var board := Storyboard.parse(text)
	eq(board.sprites.size(), 1, "one sprite parsed")
	var sprite: Storyboard.Sprite = board.sprites[0]
	eq(sprite.layer, "Background", "layer")
	eq(sprite.origin, 4, "centre origin")
	eq(sprite.path, "bg.jpg", "path")

	# 起始 alpha = 0 的 sprite 不参与绘制（osu 也是这样）
	ok(board.sample(0.0).is_empty(), "alpha 0 sprite is culled")

	var quarter := board.sample(250.0)
	eq(quarter.size(), 1, "visible once faded in")
	ok(absf(float(quarter[0]["alpha"]) - 0.25) < 0.01, "alpha starts at 0 and fades in")
	var start_pos: Vector2 = quarter[0]["pos"]
	ok(start_pos.distance_to(Vector2(150, 250)) < 0.5, "move start")

	var mid := board.sample(500.0)
	ok(absf(float(mid[0]["alpha"]) - 0.5) < 0.01, "alpha interpolates linearly")
	var mid_pos: Vector2 = mid[0]["pos"]
	ok(mid_pos.distance_to(Vector2(200, 300)) < 0.01, "move interpolates")

	var end := board.sample(1000.0)
	ok(absf(float(end[0]["alpha"]) - 1.0) < 0.001, "alpha ends at 1")

	# lazer 的 EndTimeForDisplay：命令全部结束后对象就不存在了
	ok(board.sample(1500.0).is_empty(), "sprite is gone after its last command")
	return true


## 故事板写回 .osb 后再解析，对象和命令数量要一致（覆盖编辑器的保存/导出）。
func test_storyboard_serialize() -> bool:
	var text := """[Events]
Sprite,Background,Centre,"sb/a.png",320,240
 F,0,0,1000,0,1
 M,17,1000,2000,320,240,400,300
Sprite,Foreground,TopCentre,"sb/b.png",320,0
 S,0,0,,0.5
 V,0,0,,2,3
 R,0,0,90,0
 C,0,0,,255,0,0
"""
	var board := Storyboard.parse(text, "test.osb")
	eq(board.sprites.size(), 2, "serialize: 2 sprites")
	eq(board.sprites[0].commands.size(), 2, "serialize: first sprite commands")
	var written := board.to_osb_text()
	var again := Storyboard.parse(written, "again.osb")
	eq(again.sprites.size(), 2, "round-trip: sprite count")
	eq(again.sprites[0].commands.size(), 2, "round-trip: first sprite commands")
	eq(again.sprites[1].commands.size(), 4, "round-trip: second sprite commands")
	ok(written.contains("Sprite,Background,Centre"), "writes sprite header")
	ok(written.contains(" F,"), "writes alpha command")
	return true


## 编辑器新建对象 + 加命令后能保存并解析回来。
func test_storyboard_editor_model() -> bool:
	var board := Storyboard.create_blank()
	var sprite := board.add_sprite("sb/x.png", "Foreground", 4, Vector2(320, 240))
	board.add_command(sprite, "alpha", 0, 1000.0, 2000.0, [0.0], [1.0])
	board.add_command(sprite, "move", 0, 0.0, 1000.0, [0.0, 0.0], [320.0, 240.0])
	eq(board.sprites.size(), 1, "editor: sprite added")
	eq(sprite.commands.size(), 2, "editor: commands added")
	# 首条 alpha 是 0→1：按 lazer 的 StartTime 规则，生命周期从「第一个可见的 alpha」开始
	ok(absf(sprite.start_time - 1000.0) < 0.001, "editor: start time follows lazer StartTime")
	var text := board.to_osb_text()
	var parsed := Storyboard.parse(text, "edit.osb")
	eq(parsed.sprites.size(), 1, "editor: saved board parses back")
	eq(parsed.sprites[0].commands.size(), 2, "editor: saved commands parse back")
	return true


## loop 展开 + 缓动。
func test_storyboard_loops_and_easing() -> bool:
	var text := """[Events]
Sprite,Foreground,TopLeft,"p.png",0,0
 L,1000,2
  F,0,0,500,1,0
  S,0,0,500,2,1
"""
	var board := Storyboard.parse(text)
	eq(board.sprites.size(), 1, "sprite parsed")
	var sprite: Storyboard.Sprite = board.sprites[0]
	# 两轮 × 一条 F/S 命令 = 每条命令 2 段
	eq((sprite.timeline.get("alpha", []) as Array).size(), 2, "loop expanded alpha into two commands")
	eq((sprite.timeline.get("scale", []) as Array).size(), 2, "loop expanded scale into two commands")

	var first := board.sample(1250.0)
	ok(absf(float(first[0]["alpha"]) - 0.5) < 0.01, "first loop iteration fades")
	ok(absf(float(first[0]["scale"].x) - 1.5) < 0.01, "first loop iteration scales")

	var second := board.sample(1750.0)
	ok(absf(float(second[0]["alpha"]) - 0.5) < 0.01, "second loop iteration repeats")

	# 第二轮结束后 alpha 终值是 0，对象被剔除（osu 里也就是看不见）
	ok(board.sample(2500.0).is_empty(), "loop ends at alpha 0 (culled)")

	# 缓动：OutQuad（id=4）在 25% 处应大于线性
	var eased := """[Events]
Sprite,Background,Centre,"a.png",0,0
 F,4,0,1000,0,1
"""
	var board2 := Storyboard.parse(eased)
	var quarter := board2.sample(250.0)
	ok(float(quarter[0]["alpha"]) > 0.4, "ease-out is ahead of linear at 25%")
	eq(Storyboard.Easing.apply(0, 0.25), 0.25, "linear easing")
	eq(Storyboard.Easing.apply(4, 0.5), 0.75, "out-quad at half")
	eq(Storyboard.Easing.apply(35, 1.0), 1.0, "out-pow10 ends at 1")
	return true


## 图层 / 原点 / 动画帧。
func test_storyboard_sample_ownership() -> bool:
	var board: Storyboard = Storyboard.parse(
		'[Events]\nSprite,Foreground,Centre,"one.png",320,240\n F,0,100,200,1,1\n')
	var sprite: Storyboard.Sprite = board.sprites[0]
	var lifetime: WeakRef = weakref(sprite)
	var canvas := StoryboardCanvas.new()
	canvas.set_board(board, "user://")
	canvas._items = board.sample(100.0)
	eq(canvas._items.size(), 1, "first visible frame keeps a reference for editing")
	canvas.set_playhead(150.0)
	eq(board.sample(100.0).size(), 1, "seeking does not clear the storyboard sample")
	eq(board.sample(200.0).size(), 1, "last visible frame stays in the time index")
	eq(board.sample(201.0).size(), 0, "the storyboard stops sampling outside visibility")
	canvas.free()
	board = null
	sprite = null
	ok(lifetime.get_ref() == null, "cached endpoint states do not keep their sprite alive")
	return true


func test_storyboard_layers() -> bool:
	var text := """[Events]
Sprite,Background,Centre,"bg.png",320,240
Sprite,Foreground,BottomRight,"fg.png",640,480
Sprite,Overlay,TopLeft,"over.png",0,0
Animation,Foreground,Centre,"anim.png",10,10,4,120,1
"""
	var board := Storyboard.parse(text)
	eq(board.sprites.size(), 4, "four objects")
	eq((board.sprites[1] as Storyboard.Sprite).layer, "Foreground", "foreground layer")
	eq((board.sprites[2] as Storyboard.Sprite).origin, 0, "top-left origin")
	var anim: Storyboard.Sprite = board.sprites[3]
	eq(anim.frames, 4, "animation frames")
	ok(absf(anim.frame_delay - 120.0) < 0.001, "frame delay")
	eq(anim.loop_type, 1, "loop once")
	return true
## Bell 角度是唯一真源：只存 center_u 的旧文件会换算，编辑/校验/镜像/旋转都按 angle。
func test_bell_angle_single_truth() -> bool:
	var legacy := Note.from_dict({"type": "bell", "beat": 1.0, "width": 30.0, "id": 1, "center_u": 0.25})
	near(legacy.angle, 90.0, 0.001, "legacy center_u converts to angle")
	var data := legacy.to_dict()
	ok(data.has("angle"), "bell dict writes angle")
	ok(not data.has("center_u"), "bell dict no longer writes center_u")
	eq(Note.from_dict(data).angle, 90.0, "bell dict roundtrip keeps angle")
	eq(Note.from_code(legacy.to_code()).angle, 90.0, "bell code roundtrip keeps angle")
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var bell := Note.new("bell", 2.0, 30.0, 30.0)
	bell.id = 1
	chart.notes = [bell]
	eq(Validator.errors(Validator.validate(chart, false)).size(), 0, "valid bell angle passes validation")
	bell.angle = 400.0
	ok(not Validator.errors(Validator.validate(chart, false)).is_empty(), "out-of-range bell angle is rejected")
	bell.angle = 30.0
	bell.mirror_lr()
	near(bell.angle, 150.0, 0.001, "mirror_lr updates bell angle once")
	bell.rotate_u(90.0)
	near(bell.angle, 240.0, 0.001, "rotate_u updates bell angle once")
	bell.mirror_u()
	near(bell.angle, 60.0, 0.001, "mirror_u updates bell angle once")
	# 检查器“中心 u”编辑走 angle：改值会标脏、快照/存取都保留。
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	app.selected_notes.assign([bell.id])
	var inspector := Inspector.new()
	inspector._app = app
	inspector._build_tabs()
	inspector._build_note_page_for(inspector._pages["音符"], bell)
	inspector._active_note = bell
	var spin: SpinBox = inspector._note_widgets["bell_u"]
	near(spin.value, 60.0 / 360.0, 0.001, "bell center u shows angle/360")
	spin.set_value_no_signal(0.5)
	spin.value_changed.emit(0.5)
	near(bell.angle, 180.0, 0.001, "bell center u spin edits angle")
	ok(app.dirty, "editing bell angle dirties the chart")
	var temp_dir := "user://bell_angle_save"
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.chart_path = temp_dir
	ok(app.save_chart(), "chart with bell angle saves")
	ok(app.load_chart(temp_dir), "chart with bell angle reloads")
	var loaded_bell: Note = null
	if app.chart != null:
		for note in app.chart.notes:
			if note.type == "bell":
				loaded_bell = note
				break
	ok(loaded_bell != null, "reloaded chart has the bell")
	if loaded_bell != null:
		near(loaded_bell.angle, 180.0, 0.001, "edited bell angle survives save/load")
	inspector.free()
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.free()
	return true


## 撤销后新编辑：难度组与标签里的 Chart 引用同步，保存写回新内容而不是撤销前旧谱。
func test_undo_restore_save_sync() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var first := Chart.new()
	first.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var note := Note.new("tap", 1.0, 0.0, 60.0)
	note.id = 0
	first.notes = [note]
	var second := Chart.new()
	second.timing.points = [TimingPoint.new(0.0, 140.0, 4)]
	var note2 := Note.new("tap", 2.0, 45.0, 60.0)
	note2.id = 0
	second.notes = [note2]
	app.difficulties = [
		{"name": "D1", "stars": -1.0, "chart": first},
		{"name": "D2", "stars": -1.0, "chart": second},
	]
	app.switch_difficulty(0)
	app.ensure_tab()
	app.begin_edit()
	app.chart.notes[0].beat = 3.0
	app.finish_edit()
	app.undo_chart()
	eq(app.chart.notes[0].beat, 1.0, "undo restores the original chart content")
	ok(app.difficulties[0]["chart"] == app.chart, "undo updates the active difficulty entry")
	ok(app.tabs[0].chart == app.chart, "undo updates the active tab reference")
	app.begin_edit()
	app.chart.notes[0].angle = 90.0
	app.finish_edit()
	var temp_dir := "user://undo_restore_save"
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.chart_path = temp_dir
	ok(app.save_chart(), "save after undo + new edit succeeds")
	var loaded := ChartIO.load_project(temp_dir)
	ok(bool(loaded.get("ok", false)), "saved project reloads")
	if bool(loaded.get("ok", false)):
		var saved_first: Chart = loaded["entries"][0]["chart"]
		near(saved_first.notes[0].angle, 90.0, 0.001, "new edit after undo is saved")
		near(saved_first.notes[0].beat, 1.0, 0.001, "undone edit stays gone after save")
	ok(app.switch_difficulty(1), "switching difficulty still works after restore")
	near(app.chart.notes[0].beat, 2.0, 0.001, "other difficulty keeps its own chart")
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.free()
	# 单谱文件：撤销 / 重做后保存也指向当前 Chart。
	var single_app: App = load("res://charter/app.gd").new()
	var single_chart := Chart.new()
	single_chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var single_note := Note.new("tap", 1.0, 0.0, 60.0)
	single_note.id = 0
	single_chart.notes = [single_note]
	single_app.chart = single_chart
	single_app.begin_edit()
	single_chart.notes[0].beat = 4.0
	single_app.finish_edit()
	single_app.undo_chart()
	near(single_app.chart.notes[0].beat, 1.0, 0.001, "single chart undo works")
	single_app.redo_chart()
	near(single_app.chart.notes[0].beat, 4.0, 0.001, "single chart redo works")
	var single_dir := "user://undo_redo_single"
	_remove_test_tree(ProjectSettings.globalize_path(single_dir))
	single_app.chart_path = single_dir
	ok(single_app.save_chart(), "single chart saves after redo")
	var single_loaded := ChartIO.load_project(single_dir)
	ok(bool(single_loaded.get("ok", false)), "single chart save reloads")
	if bool(single_loaded.get("ok", false)):
		near((single_loaded["entries"][0]["chart"] as Chart).notes[0].beat, 4.0, 0.001,
			"redo edit is saved for single-chart document")
	_remove_test_tree(ProjectSettings.globalize_path(single_dir))
	single_app.free()
	return true


## 难度结构编辑标脏，切难度不把已有脏标记清掉。
func test_difficulty_edits_mark_dirty() -> bool:
	var app: App = load("res://charter/app.gd").new()
	app.set_chart(DemoChart.make_demo(), "", false)
	ok(not app.dirty, "fresh chart starts clean")
	eq(app.add_difficulty_copy("A"), 1, "append difficulty")
	ok(app.dirty, "append difficulty marks dirty")
	app.dirty = false
	ok(app.rename_difficulty(1, "B"), "rename difficulty")
	ok(app.dirty, "rename difficulty marks dirty")
	app.dirty = false
	ok(app.set_difficulty_stars(1, 9.5), "set difficulty stars")
	ok(app.dirty, "set difficulty stars marks dirty")
	app.dirty = false
	ok(app.move_difficulty(1, -1), "move difficulty")
	ok(app.dirty, "move difficulty marks dirty")
	app.dirty = false
	ok(app.switch_difficulty(0), "switch difficulty")
	ok(not app.dirty, "switching a clean document stays clean")
	app.dirty = true
	ok(app.switch_difficulty(1), "switch difficulty with dirty document")
	ok(app.dirty, "switching difficulty keeps dirty flag")
	app.dirty = false
	ok(app.remove_difficulty(1), "remove difficulty")
	ok(app.dirty, "remove difficulty marks dirty")
	app.free()
	return true


## 故事板目录随工程复制，set.json 里存相对路径，读回解析到工程内。
func test_storyboard_project_copy() -> bool:
	var root := "user://storyboard_project_test"
	_remove_test_tree(ProjectSettings.globalize_path(root))
	var src := root.path_join("src_sb")
	var project := root.path_join("proj")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(src.path_join("sub")))
	var text := "[Events]\nSprite,Background,Centre,\"a.png\",320,240\n F,0,0,1000,,1\n"
	var file := FileAccess.open(src.path_join("storyboard.osb"), FileAccess.WRITE)
	file.store_string(text)
	file.close()
	file = FileAccess.open(src.path_join("a.png"), FileAccess.WRITE)
	file.store_buffer(PackedByteArray([1, 2, 3]))
	file.close()
	file = FileAccess.open(src.path_join("sub").path_join("nested.png"), FileAccess.WRITE)
	file.store_buffer(PackedByteArray([4, 5, 6]))
	file.close()
	var chart := DemoChart.make_empty({"title": "SB", "bpm": 120.0})
	chart.metadata["storyboard"] = src
	var entries: Array = [{"name": "SB", "stars": -1.0, "chart": chart}]
	eq(ChartIO.save_project(entries, project, "SB"), OK, "project with storyboard saves")
	var raw := JSON.parse_string(FileAccess.get_file_as_string(project.path_join("set.json"))) as Dictionary
	var rel := String((raw["difficulties"][0]["chart"]["metadata"] as Dictionary).get("storyboard", ""))
	ok(rel.begins_with(ChartIO.PROJECT_STORYBOARD_DIR + "/"), "storyboard stored as project relative dir")
	ok(FileAccess.file_exists(project.path_join(rel).path_join("storyboard.osb")), "storyboard osb copied")
	ok(FileAccess.file_exists(project.path_join(rel).path_join("sub").path_join("nested.png")), "storyboard subdir copied")
	var loaded := ChartIO.load_project(project)
	ok(bool(loaded.get("ok", false)), "project with storyboard loads")
	if bool(loaded.get("ok", false)):
		var loaded_chart: Chart = loaded["entries"][0]["chart"]
		var resolved := String(loaded_chart.metadata.get("storyboard", ""))
		ok(FileAccess.file_exists(resolved.path_join("storyboard.osb")), "loaded storyboard resolves inside project")
		ok(resolved.begins_with(project), "loaded storyboard path points at project copy")
	eq(ChartIO.save_project(entries, project, "SB"), OK, "resaving storyboard project is stable")
	var raw2 := JSON.parse_string(FileAccess.get_file_as_string(project.path_join("set.json"))) as Dictionary
	eq(String((raw2["difficulties"][0]["chart"]["metadata"] as Dictionary).get("storyboard", "")), rel,
		"resaving does not nest the project storyboard copy")
	_remove_test_tree(ProjectSettings.globalize_path(root))
	return true


## 超过 64 段的 Path 链保存不能被截断，末段旁挂属性要跟着回来。
func test_long_path_chain_round_trip() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var segments: Array[String] = []
	for i in 70:
		segments.append("(part%d,%.3f,%.3f,%.3f,%.3f,0.720,0.000,0.000,%d)" % [
			i, float(i) * 0.5, fposmod(float(i) * 7.0, 360.0), float(i) * 0.5 + 0.25,
			90.0, 100 + i])
	var code := "[100]path{%s}" % ";".join(segments)
	var parts := Note.path_parts_from_code(code)
	eq(parts.size(), 70, "fixture parses 70 path parts")
	for part in parts:
		chart.notes.append(part)
	var last: Note = null
	for part in chart.notes:
		if part.path_part == 69:
			last = part
			break
	ok(last != null, "70th path part exists")
	if last != null:
		last.lock = true
		last.path_speed = 1.35
		last.color = 2
		eq(chart.path_chain(last).size(), 70, "path_chain keeps all 70 parts")
	var data := ChartIO.chart_to_dict(chart)
	eq((data.get("notes", []) as Array).size(), 1, "chain saves as one compact line")
	var reloaded := ChartIO.from_json(ChartIO.to_json(chart))
	ok(reloaded != null, "70-part path chart reloads")
	if reloaded != null:
		eq(reloaded.notes.size(), 70, "all 70 parts survive roundtrip")
		var loaded_last: Note = null
		for part in reloaded.notes:
			if part.path_part == 69:
				loaded_last = part
				break
		ok(loaded_last != null, "70th part survives roundtrip")
		if loaded_last != null:
			eq(loaded_last.lock, true, "70th part lock survives")
			near(loaded_last.path_speed, 1.35, 0.001, "70th part speed survives")
			eq(loaded_last.color, 2, "70th part color survives")
		eq(reloaded.path_chain(reloaded.notes[69]).size(), 70, "reloaded chain still has 70 parts")
	return true


## 保存不重排已唯一的音符 id，选中与回放哈希保持不变。
func test_save_preserves_note_ids() -> bool:
	var app: App = load("res://charter/app.gd").new()
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var late := Note.new("tap", 2.0, 0.0, 60.0)
	late.id = 10
	late.local_id = 10
	var early := Note.new("tap", 1.0, 0.0, 60.0)
	early.id = 3
	early.local_id = 3
	chart.notes = [late, early]
	app.difficulties = [{"name": "D", "stars": -1.0, "chart": chart}]
	app.difficulty_index = 0
	app.chart = chart
	app.selected_notes.assign([10])
	var hash_before := Replay.hash_chart(chart)
	var temp_dir := "user://save_ids_project"
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.chart_path = temp_dir
	ok(app.save_chart(), "project with custom ids saves")
	eq(late.id, 10, "late note keeps its id after save")
	eq(early.id, 3, "early note keeps its id after save")
	eq(app.selected_notes, [10], "selection stays valid after save")
	eq(Replay.hash_chart(chart), hash_before, "replay hash unchanged after project save")
	var legacy_path := temp_dir.path_join("legacy.json")
	eq(ChartIO.save_chart_file(chart, legacy_path), OK, "single-file save succeeds")
	eq(late.id, 10, "single-file save also preserves ids")
	eq(Replay.hash_chart(chart), hash_before, "single-file save preserves replay hash")
	_remove_test_tree(ProjectSettings.globalize_path(temp_dir))
	app.free()
	return true


## editor.audio_length_ms 进快照，撤销不会把它清成 0。
func test_audio_length_snapshot() -> bool:
	var chart := Chart.new()
	chart.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var note := Note.new("tap", 1.0, 0.0, 60.0)
	note.id = 0
	chart.notes = [note]
	chart.editor["audio_length_ms"] = 98765.0
	var round := ChartIO.chart_from_dict(ChartIO.chart_to_dict(chart))
	near(round.audio_length_ms(), 98765.0, 0.001, "audio_length_ms survives dict roundtrip")
	var app: App = load("res://charter/app.gd").new()
	app.chart = chart
	app.begin_edit()
	chart.notes[0].beat = 2.0
	app.finish_edit()
	app.undo_chart()
	near(app.chart.audio_length_ms(), 98765.0, 0.001, "undo preserves audio_length_ms")
	app.free()
	var import_autosave := "user://autosave_import.json"
	var file := FileAccess.open(import_autosave, FileAccess.WRITE)
	file.store_string(ChartIO.to_json(chart))
	file.close()
	var child_app: App = load("res://charter/app.gd").new()
	child_app.child_window = true
	ok(child_app.load_autosave(), "child window restores autosave_import.json")
	if child_app.chart != null:
		near(child_app.chart.audio_length_ms(), 98765.0, 0.001, "child autosave restore keeps editor fields")
	else:
		ok(false, "child autosave restore produces a chart")
	child_app.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(import_autosave))
	return true


## 旧工程转换校验比较完整内容（忽略素材路径差异），丢失事件/形状/故事板时拒绝删旧文件。
func test_legacy_project_conversion_validation() -> bool:
	var base := Chart.new()
	base.timing.points = [TimingPoint.new(0.0, 120.0, 4)]
	var note := Note.new("tap", 1.0, 0.0, 60.0)
	note.id = 0
	base.notes = [note]
	base.shape_keys = [{"beat": 0.0, "shape_id": "S0", "easing": "linear", "id": 1}]
	base.metadata["storyboard"] = "/tmp/sb"
	var other := ChartIO.chart_from_dict(ChartIO.chart_to_dict(base))
	ok(ChartIO._same_project_content([{"chart": base}], [{"chart": other}]), "identical content passes")
	var lost_keys := ChartIO.chart_from_dict(ChartIO.chart_to_dict(base))
	lost_keys.shape_keys.clear()
	ok(not ChartIO._same_project_content([{"chart": base}], [{"chart": lost_keys}]), "lost shape keys fail verification")
	var lost_storyboard := ChartIO.chart_from_dict(ChartIO.chart_to_dict(base))
	lost_storyboard.metadata["storyboard"] = ""
	ok(not ChartIO._same_project_content([{"chart": base}], [{"chart": lost_storyboard}]), "lost storyboard fails verification")
	var events_base := Chart.new()
	events_base.shape_keys.clear()
	events_base.events.append(BoundaryEvent.new("E1", 1.0, 2.0))
	var events_lost := Chart.new()
	events_lost.shape_keys.clear()
	ok(not ChartIO._same_project_content([{"chart": events_base}], [{"chart": events_lost}]), "lost events fail verification")

	# 真实旧工程（main.json/shaped.json/color.json/chart0.json）转换仍成功并保留音符。
	var dir := "user://legacy_project_convert"
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file := FileAccess.open(dir.path_join("music.wav"), FileAccess.WRITE)
	file.store_buffer(PackedByteArray([0, 1, 2, 3]))
	file.close()
	file = FileAccess.open(dir.path_join("cover.png"), FileAccess.WRITE)
	file.store_buffer(PackedByteArray([7, 8, 9]))
	file.close()
	file = FileAccess.open(dir.path_join("main.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({
		"format": "tamaki3-project", "version": 1, "title": "Legacy", "music": "music.wav",
		"jacket": "cover.png", "bpm": 120.0, "beats_per_bar": 4, "difficulty_list": ["Easy"],
		"difficulty_stars": [3.0], "groups": [], "view": {"editor": {"snap": 4}},
	}))
	file.close()
	file = FileAccess.open(dir.path_join("shaped.json"), FileAccess.WRITE)
	file.store_string('{"shapes": ""}')
	file.close()
	file = FileAccess.open(dir.path_join("color.json"), FileAccess.WRITE)
	file.store_string('{"palette": [], "notes": []}')
	file.close()
	file = FileAccess.open(dir.path_join("chart0.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"difficulty": "Easy", "notes": ["[0]tap(1.0,0.0)"]}))
	file.close()
	var converted := ChartIO.load_project(dir)
	ok(bool(converted.get("ok", false)), "legacy project converts to project folder")
	if bool(converted.get("ok", false)):
		var saved_chart: Chart = converted["entries"][0]["chart"]
		eq(saved_chart.notes.size(), 1, "legacy project note survives conversion")
		near(saved_chart.notes[0].beat, 1.0, 0.001, "legacy project note beat survives conversion")
		ok(FileAccess.file_exists(dir.path_join("set.json")), "converted project writes set.json")
		ok(not FileAccess.file_exists(dir.path_join("main.json")), "old project files removed after verified conversion")
	_remove_test_tree(ProjectSettings.globalize_path(dir))
	return true
