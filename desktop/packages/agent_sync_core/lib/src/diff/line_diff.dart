import '../models/diff_models.dart';
import '../models/enums.dart';

/// Result of computing a line-level Myers `O(ND)` unified diff.
class LineDiffResult {
  const LineDiffResult({
    required this.hasChanges,
    required this.hunks,
    required this.unifiedDiff,
  });

  final bool hasChanges;
  final List<DiffHunk> hunks;
  final String unifiedDiff;
}

/// Computes a Myers `O(ND)` shortest-edit-script unified diff between [oldText]
/// and [newText].
///
/// Normalizes `\r\n` and `\r` to `\n`. Returns empty [hunks] and empty
/// [unifiedDiff] when the normalized texts are identical.
LineDiffResult computeLineDiff({
  required String oldText,
  required String newText,
  int contextLines = 3,
  String oldLabel = 'target',
  String newLabel = 'canonical',
}) {
  final oldLines = _splitLines(oldText);
  final newLines = _splitLines(newText);

  if (_listsEqual(oldLines, newLines)) {
    return const LineDiffResult(
      hasChanges: false,
      hunks: <DiffHunk>[],
      unifiedDiff: '',
    );
  }

  var prefix = 0;
  final minLen = oldLines.length < newLines.length
      ? oldLines.length
      : newLines.length;
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }

  var suffix = 0;
  while (suffix < (minLen - prefix) &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }

  final oldMid = oldLines.sublist(prefix, oldLines.length - suffix);
  final newMid = newLines.sublist(prefix, newLines.length - suffix);
  final midOps = _myersDiff(oldMid, newMid);

  final allOps = <_NumberedOp>[];
  var oldNum = 1;
  var newNum = 1;

  for (var i = 0; i < prefix; i++) {
    allOps.add(
      _NumberedOp(
        kind: DiffLineKind.context,
        content: oldLines[i],
        oldLineNumber: oldNum++,
        newLineNumber: newNum++,
      ),
    );
  }

  for (final op in midOps) {
    switch (op.kind) {
      case DiffLineKind.context:
        allOps.add(
          _NumberedOp(
            kind: DiffLineKind.context,
            content: op.content,
            oldLineNumber: oldNum++,
            newLineNumber: newNum++,
          ),
        );
      case DiffLineKind.removed:
        allOps.add(
          _NumberedOp(
            kind: DiffLineKind.removed,
            content: op.content,
            oldLineNumber: oldNum++,
          ),
        );
      case DiffLineKind.added:
        allOps.add(
          _NumberedOp(
            kind: DiffLineKind.added,
            content: op.content,
            newLineNumber: newNum++,
          ),
        );
    }
  }

  for (var i = oldLines.length - suffix; i < oldLines.length; i++) {
    allOps.add(
      _NumberedOp(
        kind: DiffLineKind.context,
        content: oldLines[i],
        oldLineNumber: oldNum++,
        newLineNumber: newNum++,
      ),
    );
  }

  final hunks = _buildHunks(allOps, contextLines: contextLines);
  final diffBuf = StringBuffer()
    ..writeln('--- $oldLabel')
    ..writeln('+++ $newLabel');
  for (final hunk in hunks) {
    diffBuf.writeln(hunk.header);
    for (final line in hunk.lines) {
      final sigil = switch (line.kind) {
        DiffLineKind.context => ' ',
        DiffLineKind.removed => '-',
        DiffLineKind.added => '+',
      };
      diffBuf.writeln('$sigil${line.content}');
    }
  }

  return LineDiffResult(
    hasChanges: true,
    hunks: List<DiffHunk>.unmodifiable(hunks),
    unifiedDiff: diffBuf.toString().trimRight(),
  );
}

List<String> _splitLines(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (normalized.isEmpty) return const <String>[];
  final parts = normalized.split('\n');
  if (normalized.endsWith('\n') && parts.isNotEmpty && parts.last.isEmpty) {
    parts.removeLast();
  }
  return parts;
}

bool _listsEqual(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<_RawOp> _myersDiff(List<String> oldMid, List<String> newMid) {
  final m = oldMid.length;
  final n = newMid.length;
  if (m == 0 && n == 0) return const <_RawOp>[];
  if (m == 0) {
    return <_RawOp>[
      for (final line in newMid) _RawOp(DiffLineKind.added, line),
    ];
  }
  if (n == 0) {
    return <_RawOp>[
      for (final line in oldMid) _RawOp(DiffLineKind.removed, line),
    ];
  }

  final maxD = m + n;
  const maxAllowedD = 2000;
  if (maxD > maxAllowedD) {
    return <_RawOp>[
      for (final line in oldMid) _RawOp(DiffLineKind.removed, line),
      for (final line in newMid) _RawOp(DiffLineKind.added, line),
    ];
  }

  final offset = maxD;
  final v = List<int>.filled(2 * maxD + 1, 0);
  final trace = <List<int>>[];
  var foundD = -1;

  for (var d = 0; d <= maxD; d++) {
    trace.add(List<int>.from(v));
    for (var k = -d; k <= d; k += 2) {
      final int xStart;
      if (k == -d || (k != d && v[k - 1 + offset] < v[k + 1 + offset])) {
        xStart = v[k + 1 + offset];
      } else {
        xStart = v[k - 1 + offset] + 1;
      }
      var x = xStart;
      var y = x - k;
      while (x < m && y < n && oldMid[x] == newMid[y]) {
        x++;
        y++;
      }
      v[k + offset] = x;
      if (x >= m && y >= n) {
        foundD = d;
        break;
      }
    }
    if (foundD >= 0) break;
  }

  if (foundD < 0) {
    return <_RawOp>[
      for (final line in oldMid) _RawOp(DiffLineKind.removed, line),
      for (final line in newMid) _RawOp(DiffLineKind.added, line),
    ];
  }

  var x = m;
  var y = n;
  final reversed = <_RawOp>[];
  for (var d = foundD; d >= 0; d--) {
    if (d == 0) {
      while (x > 0 && y > 0) {
        x--;
        y--;
        reversed.add(_RawOp(DiffLineKind.context, oldMid[x]));
      }
      break;
    }

    final vPrev = trace[d];
    final k = x - y;
    final int prevK;
    if (k == -d || (k != d && vPrev[k - 1 + offset] < vPrev[k + 1 + offset])) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = vPrev[prevK + offset];
    final prevY = prevX - prevK;

    while (x > prevX && y > prevY) {
      x--;
      y--;
      reversed.add(_RawOp(DiffLineKind.context, oldMid[x]));
    }
    if (x == prevX) {
      y--;
      reversed.add(_RawOp(DiffLineKind.added, newMid[y]));
    } else {
      x--;
      reversed.add(_RawOp(DiffLineKind.removed, oldMid[x]));
    }
  }

  return reversed.reversed.toList();
}

List<DiffHunk> _buildHunks(
  List<_NumberedOp> ops, {
  required int contextLines,
}) {
  final changeIndices = <int>[];
  for (var i = 0; i < ops.length; i++) {
    if (ops[i].kind != DiffLineKind.context) {
      changeIndices.add(i);
    }
  }
  if (changeIndices.isEmpty) return const <DiffHunk>[];

  final hunks = <DiffHunk>[];
  var rangeStart = (changeIndices.first - contextLines).clamp(0, ops.length - 1);
  var rangeEnd = (changeIndices.first + contextLines).clamp(0, ops.length - 1);

  for (var i = 1; i < changeIndices.length; i++) {
    final idx = changeIndices[i];
    final candidateStart = (idx - contextLines).clamp(0, ops.length - 1);
    final candidateEnd = (idx + contextLines).clamp(0, ops.length - 1);
    if (candidateStart <= rangeEnd + 1) {
      if (candidateEnd > rangeEnd) rangeEnd = candidateEnd;
    } else {
      hunks.add(_finalizeHunk(ops, rangeStart, rangeEnd));
      rangeStart = candidateStart;
      rangeEnd = candidateEnd;
    }
  }
  hunks.add(_finalizeHunk(ops, rangeStart, rangeEnd));
  return hunks;
}

DiffHunk _finalizeHunk(List<_NumberedOp> ops, int start, int end) {
  final slice = ops.sublist(start, end + 1);
  var oldCount = 0;
  var newCount = 0;
  int? firstOld;
  int? firstNew;

  for (final op in slice) {
    if (op.kind != DiffLineKind.added) {
      oldCount++;
      firstOld ??= op.oldLineNumber;
    }
    if (op.kind != DiffLineKind.removed) {
      newCount++;
      firstNew ??= op.newLineNumber;
    }
  }

  var oldBefore = 0;
  var newBefore = 0;
  for (var i = 0; i < start; i++) {
    if (ops[i].kind != DiffLineKind.added) oldBefore++;
    if (ops[i].kind != DiffLineKind.removed) newBefore++;
  }

  final oldStart = oldCount == 0 ? oldBefore : (firstOld ?? 1);
  final newStart = newCount == 0 ? newBefore : (firstNew ?? 1);
  final header = '@@ -$oldStart,$oldCount +$newStart,$newCount @@';

  return DiffHunk(
    oldStart: oldStart,
    oldCount: oldCount,
    newStart: newStart,
    newCount: newCount,
    header: header,
    lines: List<DiffLine>.unmodifiable(<DiffLine>[
      for (final op in slice)
        DiffLine(
          kind: op.kind,
          content: op.content,
          oldLineNumber: op.oldLineNumber,
          newLineNumber: op.newLineNumber,
        ),
    ]),
  );
}

class _RawOp {
  const _RawOp(this.kind, this.content);

  final DiffLineKind kind;
  final String content;
}

class _NumberedOp {
  const _NumberedOp({
    required this.kind,
    required this.content,
    this.oldLineNumber,
    this.newLineNumber,
  });

  final DiffLineKind kind;
  final String content;
  final int? oldLineNumber;
  final int? newLineNumber;
}
