import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_choice_chip.dart';
import '../../../shared/widgets/app_toggle.dart';
import '../../../shared/widgets/desktop_popup_menu.dart';

/// Scheduled Git backup configuration and status card backed by `BackupScheduler`.
class ScheduledBackupCard extends StatefulWidget {
  const ScheduledBackupCard({
    required this.scheduleState,
    required this.isRunningNow,
    required this.onSaveConfig,
    required this.onRunNow,
    super.key,
  });

  final BackupScheduleState? scheduleState;
  final bool isRunningNow;
  final Future<String?> Function(BackupScheduleConfig config) onSaveConfig;
  final VoidCallback onRunNow;

  @override
  State<ScheduledBackupCard> createState() => _ScheduledBackupCardState();
}

class _ScheduledBackupCardState extends State<ScheduledBackupCard> {
  late TextEditingController _timeController;
  late TextEditingController _cronController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final cfg = widget.scheduleState?.config ?? const BackupScheduleConfig();
    _timeController = TextEditingController(text: cfg.timeOfDay);
    _cronController = TextEditingController(text: cfg.cronExpression);
  }

  @override
  void didUpdateWidget(covariant ScheduledBackupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldCfg = oldWidget.scheduleState?.config;
    final newCfg = widget.scheduleState?.config;
    if (newCfg != null && oldCfg?.timeOfDay != newCfg.timeOfDay) {
      _timeController.text = newCfg.timeOfDay;
    }
    if (newCfg != null && oldCfg?.cronExpression != newCfg.cronExpression) {
      _cronController.text = newCfg.cronExpression;
    }
  }

  @override
  void dispose() {
    _timeController.dispose();
    _cronController.dispose();
    super.dispose();
  }

  BackupScheduleConfig _mergeControllerInputs(BackupScheduleConfig next) {
    if (next.frequency == BackupFrequency.daily ||
        next.frequency == BackupFrequency.weekly) {
      return next.copyWith(timeOfDay: _timeController.text.trim());
    }
    if (next.frequency == BackupFrequency.customCron) {
      return next.copyWith(cronExpression: _cronController.text.trim());
    }
    return next;
  }

  Future<void> _applyConfig(BackupScheduleConfig next) async {
    final merged = _mergeControllerInputs(next);
    try {
      CronExpression.fromConfig(merged);
    } on FormatException catch (err) {
      if (!mounted) return;
      setState(() => _validationError = err.message);
      return;
    }
    final err = await widget.onSaveConfig(merged);
    if (!mounted) return;
    setState(() => _validationError = err);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final st = widget.scheduleState;
    final cfg = st?.config ?? const BackupScheduleConfig();

    final cronPreview = _computeCronPreview(cfg);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '定时 Git 备份调度',
                      style: t.sans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      Platform.isMacOS
                          ? '按本地时间备份，退出应用后由 macOS 在后台唤起'
                          : '应用运行期间按本地时间备份，重新打开时补跑',
                      style: t.sans(fontSize: 11, color: t.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AppToggle(
                value: cfg.enabled,
                semanticLabel: '启用定时 Git 备份',
                onChanged: (bool next) =>
                    _applyConfig(cfg.copyWith(enabled: next)),
              ),
            ],
          ),
          if (cfg.enabled &&
              st != null &&
              !st.isActive &&
              st.inactiveReason != null) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: t.statusWarningTint,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              ),
              child: Text(
                '当前未激活：${st.inactiveReason}',
                style: t.sans(fontSize: 11, color: t.statusWarning),
              ),
            ),
          ] else if (st != null &&
              st.isActive &&
              st.lastStatus != null &&
              st.lastStatus != BackupStatus.pushed &&
              st.lastStatus != BackupStatus.clean &&
              st.lastError != null &&
              st.lastError!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: st.lastStatus == BackupStatus.behindOrDiverged ||
                        st.lastStatus == BackupStatus.checkFailed
                    ? t.statusWarningTint
                    : t.statusErrorTint,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              ),
              child: Text(
                '上次定时执行未完成：${st.lastError!.trim()}',
                style: t.sans(
                  fontSize: 11,
                  color: st.lastStatus == BackupStatus.behindOrDiverged ||
                          st.lastStatus == BackupStatus.checkFailed
                      ? t.statusWarning
                      : t.statusError,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final freq in BackupFrequency.values)
                AppChoiceChip(
                  label: _freqLabel(freq),
                  selected: cfg.frequency == freq,
                  onTap: () => _applyConfig(cfg.copyWith(frequency: freq)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (cfg.frequency == BackupFrequency.daily ||
                  cfg.frequency == BackupFrequency.weekly)
                SizedBox(
                  width: 145,
                  child: TextField(
                    controller: _timeController,
                    style: t.tabularMono(fontSize: 11.5, color: t.textPrimary),
                    decoration: InputDecoration(
                      labelText: '触发时间 (HH:MM)',
                      labelStyle: t.sans(fontSize: 10.5, color: t.textSecondary),
                      isDense: true,
                      filled: true,
                      fillColor: t.bgCanvas,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: t.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: t.borderSubtle),
                      ),
                    ),
                    onSubmitted: (String val) =>
                        _applyConfig(cfg.copyWith(timeOfDay: val.trim())),
                  ),
                ),
              if (cfg.frequency == BackupFrequency.weekly)
                DesktopSelect<int>(
                  label: '每周备份执行日',
                  value: cfg.weekday.clamp(1, 7),
                  options: const {
                    DateTime.monday: '每周一',
                    DateTime.tuesday: '每周二',
                    DateTime.wednesday: '每周三',
                    DateTime.thursday: '每周四',
                    DateTime.friday: '每周五',
                    DateTime.saturday: '每周六',
                    DateTime.sunday: '每周日',
                  },
                  onChanged: (day) => _applyConfig(cfg.copyWith(weekday: day)),
                ),
              if (cfg.frequency == BackupFrequency.customCron)
                SizedBox(
                  width: 210,
                  child: TextField(
                    controller: _cronController,
                    style: t.tabularMono(fontSize: 11.5, color: t.textPrimary),
                    decoration: InputDecoration(
                      labelText: '5 段 Cron 表达式',
                      labelStyle: t.sans(fontSize: 10.5, color: t.textSecondary),
                      isDense: true,
                      filled: true,
                      fillColor: t.bgCanvas,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: t.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: t.borderSubtle),
                      ),
                    ),
                    onSubmitted: (String val) =>
                        _applyConfig(cfg.copyWith(cronExpression: val.trim())),
                  ),
                ),
              if (cfg.frequency != BackupFrequency.hourly)
                AppButton.secondary(
                  label: '应用调度',
                  compact: true,
                  onPressed: () {
                    if (cfg.frequency == BackupFrequency.customCron) {
                      _applyConfig(
                        cfg.copyWith(
                          cronExpression: _cronController.text.trim(),
                        ),
                      );
                    } else {
                      _applyConfig(
                        cfg.copyWith(timeOfDay: _timeController.text.trim()),
                      );
                    }
                  },
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  AppToggle(
                    value: cfg.skipIfClean,
                    semanticLabel: '无变更时跳过',
                    onChanged: (bool v) =>
                        _applyConfig(cfg.copyWith(skipIfClean: v)),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '无变更时跳过',
                    style: t.sans(fontSize: 11, color: t.textSecondary),
                  ),
                ],
              ),
            ],
          ),
          if (_validationError != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _validationError!,
              style: t.sans(fontSize: 11, color: t.statusError),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                _buildFooterMeta(st, cronPreview),
                style: t.tabularMono(fontSize: 10.5, color: t.textMuted),
              ),
              AppButton.secondary(
                label: '立即执行一次',
                icon: Icons.play_arrow_outlined,
                compact: true,
                isLoading: widget.isRunningNow,
                onPressed: widget.onRunNow,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _freqLabel(BackupFrequency freq) => switch (freq) {
        BackupFrequency.hourly => '每小时',
        BackupFrequency.daily => '每日 HH:MM',
        BackupFrequency.weekly => '每周',
        BackupFrequency.customCron => '自定义 Cron',
      };

  static String _computeCronPreview(BackupScheduleConfig cfg) {
    try {
      return CronExpression.fromConfig(cfg).raw;
    } on FormatException {
      return cfg.cronExpression;
    }
  }

  static String _buildFooterMeta(
    BackupScheduleState? st,
    String cronPreview,
  ) {
    final nextText = st == null || !st.isActive || st.nextRunAt == null
        ? '未激活'
        : _fmtDt(st.nextRunAt!);
    final lastSha = st?.lastCommitSha;
    final lastText = st?.lastSuccessAt == null
        ? '尚无记录'
        : '${_fmtDt(st!.lastSuccessAt!)}${lastSha != null ? ' ($lastSha)' : ''}';
    return 'Cron: $cronPreview · 下次: $nextText · 上次成功: $lastText';
  }

  static String _fmtDt(DateTime dt) {
    final l = dt.toLocal();
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '${l.month}/${l.day} $hh:$mm';
  }
}
