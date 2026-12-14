import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/core/privacy.dart';
import 'package:ferry/ui/privacy_page.dart';

/// 隐私政策的约束。
///
/// 上架应用市场的硬性要求：应用内能读到政策，且首次启动必须由用户
/// **明确点「同意」**才能继续——不能默认勾选、不能"继续使用即视为同意"。
/// 这里把这些要求钉成断言，防止以后被"顺手简化"掉。
void main() {
  group('政策正文', () {
    test('版本号是正整数，改版时要递增', () {
      expect(kPrivacyPolicyVersion, greaterThan(0));
    });

    test('每一节都有标题和至少一段正文', () {
      expect(kPrivacySections, isNotEmpty);
      for (final section in kPrivacySections) {
        expect(section.$1.trim(), isNotEmpty);
        expect(section.$2, isNotEmpty);
        for (final paragraph in section.$2) {
          expect(paragraph.trim(), isNotEmpty);
        }
      }
    });

    test('必须写明不收集个人信息和不经过服务器这两个承诺', () {
      final all = kPrivacySections
          .expand((s) => s.$2)
          .join('\n');
      expect(all.contains('不收集'), isTrue, reason: '要明确写出不收集个人信息');
      expect(all.contains('服务器'), isTrue, reason: '要说明传输不经过服务器');
    });

    test('必须包含联系方式（上架前要填真实邮箱）', () {
      final all = kPrivacySections.expand((s) => s.$2).join('\n');
      expect(all.contains('邮件'), isTrue);
      // 留了占位说明还没填真实邮箱，这里只要求字段存在，不要求已填。
      expect(kPrivacyContact.trim(), isNotEmpty);
    });
  });

  group('首次启动同意页', () {
    testWidgets('显示摘要和两个按钮', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: PrivacyGate(onAccept: () {})),
      );
      await tester.pump();

      expect(find.text('使用前请阅读隐私政策'), findsOneWidget);
      expect(find.text('同意并继续'), findsOneWidget);
      expect(find.text('不同意'), findsOneWidget);
      // 摘要要露出"不经过任何服务器"这类关键承诺。
      expect(find.textContaining('不经过任何服务器'), findsOneWidget);
    });

    testWidgets('点「同意并继续」会回调外层', (tester) async {
      var accepted = 0;
      await tester.pumpWidget(
        MaterialApp(home: PrivacyGate(onAccept: () => accepted++)),
      );
      await tester.pump();

      await tester.tap(find.text('同意并继续'));
      await tester.pump();

      expect(accepted, 1);
    });

    testWidgets('能从同意页打开完整政策', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: PrivacyGate(onAccept: () {})),
      );
      await tester.pump();

      await tester.tap(find.text('查看完整政策'));
      await tester.pumpAndSettle();

      expect(find.text('$kPrivacyAppName 隐私政策'), findsOneWidget);
      expect(find.text(kPrivacySections.first.$1), findsOneWidget);
    });
  });
}
