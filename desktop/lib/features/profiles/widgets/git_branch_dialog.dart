import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/error_banner.dart';

/// Git branch switch & create modal (`OqC2h`) with dirty-tree conflict abort
/// reporting (`dirtyFiles`).
class GitBranchDialog extends StatefulWidget {
  const GitBranchDialog({
    required this.profile,
    required this.gitStatus,
    required this.onCheckout,
    super.key,
  });

  final AgentProfile profile;
  final ProfileGitStatus gitStatus;
  final Future<GitBranchSwitchResult> Function({
    required String branchName,
    required bool createNew,
  }) onCheckout;

  static Future<GitBranchSwitchResult?> show(
    BuildContext context, {
    required AgentProfile profile,
    required ProfileGitStatus gitStatus,
    required Future<GitBranchSwitchResult> Function({
      required String branchName,
      required bool createNew,
    }) onCheckout,
  }) {
    return showDialog<GitBranchSwitchResult>(
      context: context,
      builder: (BuildContext ctx) => GitBranchDialog(
        profile: profile,
        gitStatus: gitStatus,
        onCheckout: onCheckout,
      ),
    );
  }

  @override
  State<GitBranchDialog> createState() => _GitBranchDialogState();
}

class _GitBranchDialogState extends State<GitBranchDialog> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _newBranchController = TextEditingController();
  bool _submitting = false;
  GitBranchSwitchResult? _failedResult;

  @override
  void dispose() {
    _searchController.dispose();
    _newBranchController.dispose();
    super.dispose();
  }

  Future<void> _performCheckout(
    String branchName, {
    required bool createNew,
  }) async {
    final trimmed = branchName.trim();
    if (trimmed.isEmpty || _submitting) return;
    setState(() {
      _submitting = true;
      _failedResult = null;
    });

    final result = await widget.onCheckout(
      branchName: trimmed,
      createNew: createNew,
    );
    if (!mounted) return;
    if (result.success) {
      Navigator.of(context).pop(result);
    } else {
      setState(() {
        _submitting = false;
        _failedResult = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final query = _searchController.text.trim().toLowerCase();
    final filteredBranches = widget.gitStatus.localBranches
        .where((String b) => query.isEmpty || b.toLowerCase().contains(query))
        .toList();

    return ModalDialogShell(
      title: '切换或新建 Git 分支',
      subtitle: widget.profile.name,
      maxWidth: 380,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.gitStatus.detachedHead) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: t.statusWarningTint,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: t.statusWarning),
              ),
              child: Text(
                '当前处于 Detached HEAD (${widget.gitStatus.headSha ?? ''})，建议切换到具名分支。',
                style: t.sans(fontSize: 11, color: t.textPrimary),
              ),
            ),
            const SizedBox(height: 8),
          ],

          TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            style: t.tabularMono(fontSize: 11, color: t.textPrimary),
            decoration: InputDecoration(
              hintText: '搜索本地分支...',
              prefixIcon: Icon(Icons.search, size: 15, color: t.textMuted),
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
          ),
          const SizedBox(height: 8),

          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: filteredBranches.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      '未找到匹配的本地分支',
                      textAlign: TextAlign.center,
                      style: t.sans(fontSize: 11, color: t.textMuted),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: filteredBranches.length,
                    itemBuilder: (BuildContext ctx, int idx) {
                      final branch = filteredBranches[idx];
                      final isCurrent =
                          branch == widget.gitStatus.currentBranch &&
                              !widget.gitStatus.detachedHead;
                      return InkWell(
                        onTap: _submitting || isCurrent
                            ? null
                            : () => _performCheckout(branch, createNew: false),
                        borderRadius: BorderRadius.circular(7),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          margin: const EdgeInsets.only(bottom: 3),
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? t.accentTint
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  branch,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.tabularMono(
                                    fontSize: 11,
                                    fontWeight: isCurrent
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: isCurrent
                                        ? t.accentPrimary
                                        : t.textPrimary,
                                  ),
                                ),
                              ),
                              if (isCurrent)
                                Icon(
                                  Icons.check,
                                  size: 14,
                                  color: t.accentPrimary,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: t.borderSubtle),
          const SizedBox(height: 10),

          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _newBranchController,
                  enabled: !_submitting,
                  style: t.tabularMono(fontSize: 11, color: t.textPrimary),
                  decoration: InputDecoration(
                    hintText: '输入新分支名 (checkout -b)...',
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
                ),
              ),
              const SizedBox(width: 8),
              AppButton.primary(
                label: '新建并切换',
                compact: true,
                isLoading: _submitting,
                onPressed: () => _performCheckout(
                  _newBranchController.text,
                  createNew: true,
                ),
              ),
            ],
          ),

          if (_failedResult != null) ...<Widget>[
            const SizedBox(height: 10),
            ErrorBanner(
              title: _failedResult!.conflictDetected
                  ? '工作区存在未提交改动，已安全中止切换'
                  : '分支切换失败',
              message: _failedResult!.conflictDetected
                  ? '检测到以下未提交文件可能被覆盖，已保留当前分支避免数据丢失：\n${_failedResult!.dirtyFiles.join('\n')}'
                  : (_failedResult!.errorMessage ?? 'git checkout 执行失败'),
            ),
          ],
        ],
      ),
      footer: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '切换分支后自动执行 check 与 sync',
              style: t.sans(fontSize: 10, color: t.textMuted),
            ),
          ),
          AppButton.secondary(
            label: '关闭',
            compact: true,
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
