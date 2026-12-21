import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_choice_chip.dart';

/// AI handoff prompt builder and one-click CLI delegation card matching `.pen`
/// `04` `klqwy`. Remains accessible even in `04b` clean state so 3D budget
/// trimming and new Skill/Rule authoring remain one click away.
class AiHandoffCard extends StatefulWidget {
  const AiHandoffCard({
    required this.selectedFocus,
    required this.customNote,
    required this.promptText,
    required this.isPromptEdited,
    required this.cliStatuses,
    required this.launchingAgent,
    required this.defaultTerminal,
    required this.onSelectFocus,
    required this.onCustomNoteChanged,
    required this.onPromptChanged,
    required this.onResetPrompt,
    required this.onLaunchCli,
    required this.onConfigureMissingCli,
    this.onCopyPrompt,
    super.key,
  });

  final HandoffTaskFocus selectedFocus;
  final String customNote;
  final String promptText;
  final bool isPromptEdited;
  final List<CliProbeStatus> cliStatuses;
  final AgentKind? launchingAgent;
  final TerminalKind defaultTerminal;
  final ValueChanged<HandoffTaskFocus> onSelectFocus;
  final ValueChanged<String> onCustomNoteChanged;
  final ValueChanged<String> onPromptChanged;
  final VoidCallback onResetPrompt;
  final ValueChanged<AgentKind> onLaunchCli;
  final VoidCallback onConfigureMissingCli;
  final VoidCallback? onCopyPrompt;

  static const List<AgentKind> _handoffAgents = <AgentKind>[
    AgentKind.agy,
    AgentKind.claude,
    AgentKind.opencode,
    AgentKind.codex,
    AgentKind.mcode,
  ];

  @override
  State<AiHandoffCard> createState() => _AiHandoffCardState();
}

class _AiHandoffCardState extends State<AiHandoffCard> {
  late TextEditingController _noteController;
  late TextEditingController _promptController;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.customNote);
    _promptController = TextEditingController(text: widget.promptText);
  }

  @override
  void didUpdateWidget(covariant AiHandoffCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.customNote != _noteController.text) {
      _noteController.text = widget.customNote;
    }
    if (widget.promptText != _promptController.text) {
      _promptController.value = TextEditingValue(
        text: widget.promptText,
        selection: TextSelection.collapsed(offset: widget.promptText.length),
      );
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final statusByAgent = <AgentKind, CliProbeStatus>{
      for (final s in widget.cliStatuses) s.agent: s,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.accentTint,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.accentPrimary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.auto_awesome, size: 15, color: t.accentPrimary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '一键转交智能体处理（精简提示词 · 拒绝无效追问）',
                      style: t.sans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final agent in AiHandoffCard._handoffAgents)
                    _HandoffCliButton(
                      agent: agent,
                      status: statusByAgent[agent],
                      isLaunching: widget.launchingAgent == agent,
                      onPressed: () {
                        final available =
                            statusByAgent[agent]?.isAvailable ?? false;
                        if (!available) {
                          ScaffoldMessenger.maybeOf(context)
                            ?..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  '未检测到 ${agent.cliCommand} CLI，请先在「设置与日志」配置路径',
                                ),
                                action: SnackBarAction(
                                  label: '去配置',
                                  onPressed: widget.onConfigureMissingCli,
                                ),
                              ),
                            );
                          return;
                        }
                        widget.onLaunchCli(agent);
                      },
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '预设任务:',
                style: t.sans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: t.textSecondary,
                ),
              ),
              for (final focus in HandoffTaskFocus.values)
                AppChoiceChip(
                  label: _focusLabel(focus),
                  selected: widget.selectedFocus == focus,
                  onTap: () => widget.onSelectFocus(focus),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _noteController,
            onChanged: widget.onCustomNoteChanged,
            style: t.sans(fontSize: 11.5, color: t.textPrimary),
            decoration: InputDecoration(
              hintText: '补充给智能体的附加说明（可选，例如保留某段本地配置）...',
              hintStyle: t.sans(fontSize: 11, color: t.textMuted),
              isDense: true,
              filled: true,
              fillColor: t.bgSurface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _promptController,
            onChanged: widget.onPromptChanged,
            minLines: 4,
            maxLines: 7,
            style: t.tabularMono(
              fontSize: 11,
              color: t.textPrimary,
              height: 1.45,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: t.bgSurface,
              contentPadding: const EdgeInsets.all(10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                widget.defaultTerminal == TerminalKind.warp
                    ? 'Warp 终端会自动将提示词写入剪贴板，启动后可直接粘贴'
                    : '启动 CLI 时将以当前配置目录作为 cwd，并可随时编辑上方提示词',
                style: t.sans(fontSize: 10.5, color: t.textSecondary),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  if (widget.isPromptEdited)
                    AppButton.secondary(
                      label: '恢复生成内容',
                      icon: Icons.undo,
                      compact: true,
                      onPressed: widget.onResetPrompt,
                    ),
                  AppButton.secondary(
                    label: '复制提示词',
                    icon: Icons.copy,
                    compact: true,
                    onPressed: () {
                      if (widget.onCopyPrompt != null) {
                        widget.onCopyPrompt!();
                        return;
                      }
                      Clipboard.setData(
                        ClipboardData(text: _promptController.text),
                      );
                      ScaffoldMessenger.maybeOf(context)
                        ?..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('已复制转交提示词到剪贴板'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                    },
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _focusLabel(HandoffTaskFocus focus) => switch (focus) {
    HandoffTaskFocus.reconcileDiffAndSkills => '归并新技能与 Diff',
    HandoffTaskFocus.resolveGitConflict => '解决 Git 分叉与冲突',
    HandoffTaskFocus.trim3DBudget => '精简 3D 预算',
    HandoffTaskFocus.troubleshootSync => '排查同步异常',
    HandoffTaskFocus.createSkillOrRule => '新增 Skill / Rule',
  };
}

class _HandoffCliButton extends StatelessWidget {
  const _HandoffCliButton({
    required this.agent,
    required this.status,
    required this.isLaunching,
    required this.onPressed,
  });

  final AgentKind agent;
  final CliProbeStatus? status;
  final bool isLaunching;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final available = status?.isAvailable ?? false;

    return Tooltip(
      message: available
          ? '携带上方提示词在终端打开 ${agent.displayName}'
          : '未检测到 ${agent.cliCommand}（点击跳转配置）',
      child: InkWell(
        onTap: isLaunching ? null : onPressed,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: t.bgSurface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: t.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (isLaunching)
                SizedBox(
                  width: 8,
                  height: 8,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    valueColor: AlwaysStoppedAnimation<Color>(t.accentPrimary),
                  ),
                )
              else
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: available ? t.statusHealthy : t.textMuted,
                    shape: BoxShape.circle,
                  ),
                ),
              const SizedBox(width: 6),
              Text(
                agent.displayName,
                style: t.sans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: available ? t.textPrimary : t.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
