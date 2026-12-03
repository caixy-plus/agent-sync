import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const calc = BudgetCalculator();

  group('BudgetCalculator', () {
    test('countCliLines matches wc -l plus final non-LF line parity', () {
      expect(calc.countCliLines(''), 0);
      expect(calc.countCliLines('single'), 1);
      expect(calc.countCliLines('single\n'), 1);
      expect(calc.countCliLines('a\nb'), 2);
      expect(calc.countCliLines('a\nb\n'), 2);
    });

    test('line boundary: 159 healthy, 160 warning, 200 warning, 201 error', () {
      String makeLines(int n) => '${List<String>.filled(n, 'x').join('\n')}\n';

      expect(
        calc.measureContent(makeLines(159), path: 'a.md').status,
        BudgetStatus.healthy,
      );
      expect(
        calc.measureContent(makeLines(160), path: 'a.md').status,
        BudgetStatus.warning,
      );
      expect(
        calc.measureContent(makeLines(200), path: 'a.md').status,
        BudgetStatus.warning,
      );
      final over = calc.measureContent(makeLines(201), path: 'a.md');
      expect(over.status, BudgetStatus.error);
      expect(over.passed, isFalse);
    });

    test('byte boundary: 12288 passes (warning), 12289 fails (error), handles UTF-8', () {
      final atCap = 'a' * 12288;
      final overCap = 'a' * 12289;
      expect(
        calc.measureContent(atCap, path: 'b.md', maxLineChars: 20000).status,
        BudgetStatus.warning,
      );
      expect(
        calc.measureContent(overCap, path: 'b.md', maxLineChars: 20000).status,
        BudgetStatus.error,
      );

      // 4100 3-byte CJK runes = 12300 UTF-8 bytes > 12288 bytes.
      final utf8MultiLine = List<String>.filled(41, '中' * 100).join('\n');
      final utf8Metrics = calc.measureContent(utf8MultiLine, path: 'c.md');
      expect(utf8Metrics.bytes, greaterThan(12288));
      expect(utf8Metrics.status, BudgetStatus.error);
    });

    test('per-line rune cap: 240 warning, 300 warning, 301 error, strips trailing CR', () {
      final cr = String.fromCharCode(13);
      final line239 = '${'a' * 239}$cr\n';
      final line240 = '${'a' * 240}$cr\n';
      final line300 = '${'a' * 300}$cr\n';
      final line301 = '${'a' * 301}$cr\n';

      expect(calc.measureContent(line239, path: 'l.md').status, BudgetStatus.healthy);
      expect(calc.measureContent(line240, path: 'l.md').status, BudgetStatus.warning);
      final m300 = calc.measureContent(line300, path: 'l.md');
      expect(m300.maxLineChars, 300);
      expect(m300.status, BudgetStatus.warning);
      expect(m300.longLinesOverLimit, isEmpty);

      final m301 = calc.measureContent(line301, path: 'l.md');
      expect(m301.maxLineChars, 301);
      expect(m301.status, BudgetStatus.error);
      expect(m301.longLinesOverLimit.single.lineNumber, 1);
    });

    test('evaluateWorkspace checks instruction files and 24000-byte per-rule cap', () {
      final tempDir = Directory.systemTemp.createTempSync('agent_sync_budget_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      Directory(p.join(tempDir.path, 'global')).createSync(recursive: true);
      Directory(p.join(tempDir.path, 'rules')).createSync(recursive: true);

      File(p.join(tempDir.path, 'global', 'instructions.md'))
          .writeAsStringSync('# Global\nShort rule\n');
      File(p.join(tempDir.path, 'rules', 'ok.md'))
          .writeAsStringSync('a' * 24000);
      File(p.join(tempDir.path, 'rules', 'too-big.md'))
          .writeAsStringSync('a' * 24001);
      File(p.join(tempDir.path, 'rules', 'README.md'))
          .writeAsStringSync('a' * 50000);

      final metrics = calc.evaluateWorkspace(tempDir.path);
      expect(metrics.ruleFiles, hasLength(2));
      expect(metrics.ruleFiles[0].status, BudgetStatus.warning);
      expect(metrics.ruleFiles[1].status, BudgetStatus.error);
      expect(metrics.overallStatus, BudgetStatus.error);
      expect(metrics.allPassed, isFalse);
      expect(metrics.violations.single, contains('24001 bytes'));
    });

    test('multi-byte UTF-8 line length parity: CJK 80/100/101 and rune mode', () {
      const utf8Calc = BudgetCalculator(countLineCharsAsUtf8Bytes: true);
      const runeCalc = BudgetCalculator(countLineCharsAsUtf8Bytes: false);

      final cjk79 = '${'中' * 79}\n'; // 237 bytes (< 80% of 300)
      final cjk80 = '${'中' * 80}\n'; // 240 bytes (80% of 300)
      final cjk100 = '${'中' * 100}\n'; // 300 bytes (100% of 300)
      final cjk101 = '${'中' * 101}\n'; // 303 bytes (> 300)
      final cjk300 = '${'中' * 300}\n'; // 900 bytes (> 300)
      final emoji300 = '${'😀' * 300}\n'; // 1200 bytes (> 300)

      expect(utf8Calc.measureContent(cjk79, path: 'i.md').status, BudgetStatus.healthy);
      expect(utf8Calc.measureContent(cjk80, path: 'i.md').status, BudgetStatus.warning);

      final m100 = utf8Calc.measureContent(cjk100, path: 'i.md');
      expect(m100.maxLineChars, 300);
      expect(m100.status, BudgetStatus.warning);
      expect(m100.passed, isTrue);

      final m101 = utf8Calc.measureContent(cjk101, path: 'i.md');
      expect(m101.maxLineChars, 303);
      expect(m101.status, BudgetStatus.error);
      expect(m101.passed, isFalse);
      expect(m101.longLinesOverLimit.single.length, 303);

      final m300 = utf8Calc.measureContent(cjk300, path: 'i.md');
      expect(m300.maxLineChars, 900);
      expect(m300.status, BudgetStatus.error);

      final mEmoji = utf8Calc.measureContent(emoji300, path: 'i.md');
      expect(mEmoji.maxLineChars, 1200);
      expect(mEmoji.status, BudgetStatus.error);

      // Explicit rune mode counts Unicode scalar values instead of UTF-8 bytes.
      final rune101 = runeCalc.measureContent(cjk101, path: 'i.md');
      expect(rune101.maxLineChars, 101);
      expect(rune101.status, BudgetStatus.healthy);
      expect(rune101.passed, isTrue);
    });

    test('matches hooks/agents-md-hook.sh check on macOS multi-byte and 12288/12289 boundaries', () async {
      if (!Platform.isMacOS) return;

      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_budget_cli_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final homeDir = p.join(tempRoot.path, 'home');
      final agentsDir = p.join(homeDir, '.agent-config');
      final instrFile = File(p.join(agentsDir, 'global', 'instructions.md'))
        ..parent.createSync(recursive: true);

      final toolDir = EnvContext.fromEnvironment().toolDir;
      final hookScript = p.join(toolDir, 'hooks', 'agents-md-hook.sh');

      Future<bool> runHookCheck(String content) async {
        instrFile.writeAsStringSync(content);
        final res = await Process.run(
          '/bin/bash',
          <String>[hookScript, 'check', instrFile.path],
          environment: <String, String>{
            'HOME': homeDir,
            'AGENTS_DIR': agentsDir,
            'AGENTS_NO_NOTIFY': '1',
          },
        );
        return res.exitCode == 0;
      }

      final cases = <String, String>{
        'cjk_100': '${'中' * 100}\n',
        'cjk_101': '${'中' * 101}\n',
        'cjk_300': '${'中' * 300}\n',
        'emoji_300': '${'😀' * 300}\n',
        'bytes_12288': List<String>.filled(48, 'a' * 255).join('\n'),
        'bytes_12289': '${List<String>.filled(48, 'a' * 255).join('\n')}x',
      };

      for (final entry in cases.entries) {
        final cliPassed = await runHookCheck(entry.value);
        final dartMetrics = calc.measureContent(entry.value, path: instrFile.path);
        expect(
          dartMetrics.passed,
          equals(cliPassed),
          reason: 'Parity mismatch on ${entry.key} (maxLineChars=${dartMetrics.maxLineChars}, bytes=${dartMetrics.bytes})',
        );
      }
    });

    test('measureFile and evaluateWorkspace handle non-UTF-8 bytes safely with error metrics', () {
      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_budget_badutf8_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final agentsDir = p.join(tempRoot.path, 'agents');
      File(p.join(agentsDir, 'global', 'instructions.md'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(<int>[0xff, 0xfe, 0x80]);
      File(p.join(agentsDir, 'rules', 'bad-utf8.md'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(<int>[0xff, 0xfe, 0x81, 0x82]);

      final metrics = calc.evaluateWorkspace(agentsDir);
      expect(metrics.overallStatus, BudgetStatus.error);
      expect(metrics.primaryFile?.status, BudgetStatus.error);
      expect(metrics.ruleFiles, hasLength(1));
      expect(metrics.ruleFiles.single.status, BudgetStatus.error);
      expect(
        metrics.violations.any((v) => v.contains('bad-utf8.md')),
        isTrue,
      );
      expect(
        metrics.violations.any((v) => v.contains('instructions.md')),
        isTrue,
      );
    });
  });
}
