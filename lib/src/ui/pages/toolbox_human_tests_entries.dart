part of 'toolbox_human_tests.dart';

List<_HumanTestEntry> _humanTestEntries(AppI18n i18n) {
  return <_HumanTestEntry>[
    _HumanTestEntry(
      id: 'reaction',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_reaction.reaction_test_916776',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.reaction_4c2f3e'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.release_direction_swipe_and_color_match_reaction_modes_1675a2',
      ),
      icon: Icons.flash_on_rounded,
      accent: const Color(0xFF2F8D8E),
      pageBuilder: () => const ReactionTestPage(),
    ),
    _HumanTestEntry(
      id: 'number_memory',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_number_memory.number_memory_f515d6',
      ),
      shortTitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_typing_copy.numbers_7ef41c',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.digit_strings_colored_digits_and_equation_memory_with_ad_605760',
      ),
      icon: Icons.pin_rounded,
      accent: const Color(0xFF536CC7),
      pageBuilder: () => const NumberMemoryTestPage(),
    ),
    _HumanTestEntry(
      id: 'chimp',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_memory.chimp_test_705527',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.chimp_5f43bf'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.classic_sequential_number_and_color_sequence_modes_with_0a6f17',
      ),
      icon: Icons.grid_view_rounded,
      accent: const Color(0xFF6C8D42),
      pageBuilder: () => const ChimpTestPage(),
    ),
    _HumanTestEntry(
      id: 'typing',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_typing.typing_test_13f37f',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.typing_e312b7'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.multi_language_typing_with_live_correction_stats_for_spe_414916',
      ),
      icon: Icons.keyboard_alt_rounded,
      accent: const Color(0xFFC27A37),
      pageBuilder: () => const TypingTestPage(),
    ),
    _HumanTestEntry(
      id: 'visual_memory',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_visual_memory.visual_memory_152214',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.visual_975f26'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.remember_color_positions_in_dynamic_grids_with_stepped_d_36194a',
      ),
      icon: Icons.dashboard_customize_rounded,
      accent: const Color(0xFF8B6BC8),
      pageBuilder: () => const VisualMemoryTestPage(),
    ),
    _HumanTestEntry(
      id: 'visual_search',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_visual_search.visual_search_71d706',
      ),
      shortTitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_visual_search.search_79b8d4',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.find_targets_in_dense_grids_or_spot_differences_between_b1f699',
      ),
      icon: Icons.manage_search_rounded,
      accent: const Color(0xFF457B9D),
      pageBuilder: () => const VisualSearchTestPage(),
    ),
    _HumanTestEntry(
      id: 'aim',
      title: i18n.t('inline.ui.pages.toolbox_human_tests_aim.aim_test_70f27c'),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.aim_55bc86'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.classic_reveal_grow_moving_and_decoy_target_modes_with_h_31a8cd',
      ),
      icon: Icons.adjust_rounded,
      accent: const Color(0xFFC24D5A),
      pageBuilder: () => const AimTestPage(),
    ),
    _HumanTestEntry(
      id: 'color_vision',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_visual.color_vision_26e312',
      ),
      shortTitle: i18n.t('inline.plan300.human_tests.visual.short_title'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.odd_tile_and_mixed_match_modes_for_color_vision_and_cont_84a4d0',
      ),
      icon: Icons.palette_rounded,
      accent: const Color(0xFF3F9A6B),
      pageBuilder: () => const ColorVisionTestPage(),
    ),
    _HumanTestEntry(
      id: 'auditory',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_auditory.auditory_test_65f8f1',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.hearing_04e950'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.frequency_sensitivity_and_spatial_hearing_tests_ba2339',
      ),
      icon: Icons.hearing_rounded,
      accent: const Color(0xFF6E9BC3),
      pageBuilder: () => const AuditoryReactionTestPage(),
    ),
    _HumanTestEntry(
      id: 'acoustic_experiment',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_auditory_lab.acoustic_experiment_36e23d',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.acoustic_295bc5'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.use_the_microphone_to_observe_tone_vocal_sustain_and_amb_4839d1',
      ),
      icon: Icons.mic_external_on_rounded,
      accent: const Color(0xFF7F8B55),
      pageBuilder: () => const AcousticExperimentTestPage(),
    ),
    _HumanTestEntry(
      id: 'stroop',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.stroop_test_171f46',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.stroop_34da2e'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.configure_3_12_colors_and_judge_meaning_vs_ink_consisten_72ac37',
      ),
      icon: Icons.contrast_rounded,
      accent: const Color(0xFF5B82C2),
      pageBuilder: () => const StroopTestPage(),
    ),
    _HumanTestEntry(
      id: 'verbal_memory',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_verbal_memory.verbal_memory_4a3a76',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.verbal_5f5770'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.domain_word_banks_digit_strings_and_spatial_arrow_sequen_1f4328',
      ),
      icon: Icons.menu_book_rounded,
      accent: const Color(0xFF8F6C45),
      pageBuilder: () => const VerbalMemoryTestPage(),
    ),
    _HumanTestEntry(
      id: 'sequence_memory',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_memory.sequence_memory_8c2989',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.sequence_530f88'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.remember_the_light_sequence_and_repeat_it_322e96',
      ),
      icon: Icons.auto_awesome_motion_rounded,
      accent: const Color(0xFF7C6BC8),
      pageBuilder: () => const SequenceMemoryTestPage(),
    ),
    _HumanTestEntry(
      id: 'luck',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.luck_test_e69b0c',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.luck_0ddf94'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.single_10x_and_20x_draws_with_custom_odds_and_luck_index_ea46cd',
      ),
      icon: Icons.casino_rounded,
      accent: const Color(0xFFD0923A),
      pageBuilder: () => const LuckTestPage(),
    ),
    _HumanTestEntry(
      id: 'tap_speed',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_action.tap_speed_1d5f49',
      ),
      shortTitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_action.tap_speed_1d5f49',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_action.classic_target_chase_and_rhythm_hit_modes_for_speed_and_349b91',
      ),
      icon: Icons.touch_app_rounded,
      accent: const Color(0xFFC05180),
      pageBuilder: () => const TapSpeedTestPage(),
    ),
    _HumanTestEntry(
      id: 'time_perception',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_time_perception.time_perception_9a38e9',
      ),
      shortTitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_typing.time_b4685a',
      ),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.tap_buttons_at_planned_moments_to_test_continuous_time_p_e528f8',
      ),
      icon: Icons.timer_rounded,
      accent: const Color(0xFF4D8C9E),
      pageBuilder: () => const TimePerceptionTestPage(),
    ),
    _HumanTestEntry(
      id: 'hand_eye',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_hand_eye.hand_eye_coordination_b6b32b',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.hand_eye_2a6db7'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.tap_random_fast_moving_targets_and_track_hits_misses_and_e0f9fd',
      ),
      icon: Icons.center_focus_strong_rounded,
      accent: const Color(0xFFB55D42),
      pageBuilder: () => const HandEyeCoordinationTestPage(),
    ),
    _HumanTestEntry(
      id: 'fine_drag',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_drag_tracking.fine_drag_tracking_85aebd',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.drag_60b8b4'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests_drag_tracking.drag_a_cursor_along_a_narrow_track_for_fine_movement_con_b64547',
      ),
      icon: Icons.gesture_rounded,
      accent: const Color(0xFF4E8B6B),
      pageBuilder: () => const FineDragTrackingTestPage(),
    ),
    _HumanTestEntry(
      id: 'joystick',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_hand_eye_joystick.joystick_coordination_128f3b',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.joystick_d0f3fc'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.virtual_joystick_aim_and_fire_in_timed_or_target_count_m_a0a8ef',
      ),
      icon: Icons.gamepad_rounded,
      accent: const Color(0xFF8A6849),
      pageBuilder: () => const JoystickHandEyeCoordinationTestPage(),
    ),
    _HumanTestEntry(
      id: 'bimanual',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_bimanual.bimanual_coordination_a59f9d',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.bimanual_eb9a34'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.both_hands_respond_to_separate_cues_training_independent_23d438',
      ),
      icon: Icons.pan_tool_alt_rounded,
      accent: const Color(0xFFD08A3A),
      pageBuilder: () => const BimanualCoordinationTestPage(),
    ),
    _HumanTestEntry(
      id: 'calculation',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.calculation_test_b7f071',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.math_6e6d26'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.train_arithmetic_by_difficulty_and_operation_type_with_s_fa2af4',
      ),
      icon: Icons.calculate_rounded,
      accent: const Color(0xFF6178B8),
      pageBuilder: () => const CalculationTestPage(),
    ),
    _HumanTestEntry(
      id: 'dynamic_vision',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_dynamic_vision.dynamic_vision_4255de',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.dynamic_cf5d86'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.fast_moving_symbol_recognition_and_ball_counting_with_le_2978ad',
      ),
      icon: Icons.remove_red_eye_rounded,
      accent: const Color(0xFF407E92),
      pageBuilder: () => const DynamicVisionTestPage(),
    ),
    _HumanTestEntry(
      id: 'balance',
      title: i18n.t('toolbox.human.balance.title'),
      shortTitle: i18n.t('toolbox.human.balance.short_title'),
      subtitle: i18n.t('toolbox.human.balance.entry_subtitle'),
      icon: Icons.sports_gymnastics_rounded,
      accent: const Color(0xFF3B9D7E),
      pageBuilder: () => const BalanceTestPage(),
    ),
    _HumanTestEntry(
      id: 'dual_task',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_switching.dual_task_switching_ed2cb8',
      ),
      shortTitle: i18n.t('inline.ui.pages.toolbox_human_tests.switch_1b50e5'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.alternate_between_digit_and_color_judgments_to_measure_s_cab194',
      ),
      icon: Icons.swap_horiz_rounded,
      accent: const Color(0xFFB05C5C),
      pageBuilder: () => const DualTaskSwitchTestPage(),
    ),
    _HumanTestEntry(
      id: 'sustained_attention',
      title: i18n.t(
        'inline.ui.pages.toolbox_human_tests_cognition.sustained_attention_4512af',
      ),
      shortTitle: i18n.t('ambientCategoryFocus'),
      subtitle: i18n.t(
        'inline.ui.pages.toolbox_human_tests.go_no_go_oddball_and_n_back_tasks_with_hit_miss_and_reac_40075d',
      ),
      icon: Icons.track_changes_rounded,
      accent: const Color(0xFF6D8657),
      pageBuilder: () => const SustainedAttentionTestPage(),
    ),
  ];
}
