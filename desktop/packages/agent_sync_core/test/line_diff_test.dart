import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:test/test.dart';

void main() {
  group('computeLineDiff', () {
    test('returns empty hunks and empty unifiedDiff for identical inputs', () {
      final res = computeLineDiff(
        oldText: 'line1\nline2\nline3\n',
        newText: 'line1\nline2\nline3\n',
      );
      expect(res.hasChanges, isFalse);
      expect(res.hunks, isEmpty);
      expect(res.unifiedDiff, isEmpty);
    });

    test('normalizes CRLF line endings before comparing', () {
      final res = computeLineDiff(
        oldText: 'a\r\nb\r\nc\r\n',
        newText: 'a\nb\nc\n',
      );
      expect(res.hasChanges, isFalse);
      expect(res.hunks, isEmpty);
    });

    test('handles pure addition into empty file with @@ -0,0 +1,2 @@', () {
      final res = computeLineDiff(
        oldText: '',
        newText: 'alpha\nbeta\n',
        oldLabel: 'empty.md',
        newLabel: 'full.md',
      );
      expect(res.hasChanges, isTrue);
      expect(res.hunks.length, 1);
      final hunk = res.hunks.single;
      expect(hunk.header, '@@ -0,0 +1,2 @@');
      expect(hunk.lines.map((l) => l.kind), <DiffLineKind>[
        DiffLineKind.added,
        DiffLineKind.added,
      ]);
      expect(hunk.lines.map((l) => l.newLineNumber), <int?>[1, 2]);
      expect(hunk.lines.map((l) => l.oldLineNumber), <int?>[null, null]);
      expect(res.unifiedDiff, contains('--- empty.md'));
      expect(res.unifiedDiff, contains('+++ full.md'));
    });

    test('handles pure deletion with @@ -1,2 +0,0 @@', () {
      final res = computeLineDiff(
        oldText: 'alpha\nbeta\n',
        newText: '',
      );
      expect(res.hasChanges, isTrue);
      expect(res.hunks.length, 1);
      final hunk = res.hunks.single;
      expect(hunk.header, '@@ -1,2 +0,0 @@');
      expect(hunk.lines.map((l) => l.kind), <DiffLineKind>[
        DiffLineKind.removed,
        DiffLineKind.removed,
      ]);
      expect(hunk.lines.map((l) => l.oldLineNumber), <int?>[1, 2]);
    });

    test('separates distant hunks (>6 unchanged lines) and merges close hunks (<=6)', () {
      final oldLines = <String>[for (var i = 1; i <= 20; i++) 'line $i'];
      final farNewLines = List<String>.from(oldLines)
        ..[1] = 'line 2 edited'
        ..[15] = 'line 16 edited';
      final farDiff = computeLineDiff(
        oldText: '${oldLines.join('\n')}\n',
        newText: '${farNewLines.join('\n')}\n',
      );
      expect(farDiff.hunks.length, 2);

      final nearNewLines = List<String>.from(oldLines)
        ..[2] = 'line 3 edited'
        ..[8] = 'line 9 edited';
      final nearDiff = computeLineDiff(
        oldText: '${oldLines.join('\n')}\n',
        newText: '${nearNewLines.join('\n')}\n',
      );
      expect(nearDiff.hunks.length, 1);
    });
  });
}
