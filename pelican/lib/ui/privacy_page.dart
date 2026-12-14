import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/privacy.dart';
import 'theme.dart';

/// 隐私政策全文页。
///
/// 两处入口：首页底部的文字链接，以及首次启动同意页里的「查看完整政策」。
/// 正文来自 `core/privacy.dart`，和要填到应用市场后台的那份保持同一来源。
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('隐私政策')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.gutter,
          AppTheme.s16,
          AppTheme.gutter,
          AppTheme.s40,
        ),
        children: [
          Text(
            '$kPrivacyAppName 隐私政策',
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppTheme.s8),
          Text(
            '更新日期：$kPrivacyPolicyUpdated',
            style: const TextStyle(
              fontSize: AppTheme.tCaption,
              color: AppTheme.inkMuted,
            ),
          ),
          const SizedBox(height: AppTheme.s20),
          for (final section in kPrivacySections) ...[
            Text(
              section.$1,
              style: const TextStyle(
                fontSize: AppTheme.tBody,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            for (final paragraph in section.$2) ...[
              Text(
                // 正文里的 **xxx** 是强调标记，渲染时去掉符号即可，
                // 不引富文本解析：政策文本不追求排版花哨。
                paragraph.replaceAll('**', ''),
                style: const TextStyle(
                  fontSize: AppTheme.tLabel,
                  height: 1.7,
                  color: AppTheme.inkMuted,
                ),
              ),
              const SizedBox(height: AppTheme.s8),
            ],
            const SizedBox(height: AppTheme.s12),
          ],
        ],
      ),
    );
  }
}

/// 首次启动的隐私政策同意页。
///
/// 必须要用户**明确点「同意」**才能进主界面——应用市场审核明确要求
/// 不能默认勾选、不能"继续使用即视为同意"。
class PrivacyGate extends StatefulWidget {
  const PrivacyGate({super.key, required this.onAccept});

  /// 用户同意后回调（由外层写入偏好并切到主界面）。
  final VoidCallback onAccept;

  @override
  State<PrivacyGate> createState() => _PrivacyGateState();
}

class _PrivacyGateState extends State<PrivacyGate> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.gutter,
            AppTheme.s32,
            AppTheme.gutter,
            AppTheme.s24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Spacer(),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppTheme.brandBright.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: AppTheme.brandBright,
                  size: 28,
                ),
              ),
              const SizedBox(height: AppTheme.s20),
              Text(
                '使用前请阅读隐私政策',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: AppTheme.s12),
              Text(
                kPrivacySummary,
                style: const TextStyle(
                  fontSize: AppTheme.tLabel,
                  height: 1.7,
                  color: AppTheme.inkMuted,
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              // 用 InkWell 手写一行，保持和全站一致的点击感。
              InkWell(
                borderRadius: BorderRadius.circular(AppTheme.rSmall),
                onTap: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(builder: (_) => const PrivacyPage()),
                  );
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppTheme.s8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '查看完整政策',
                        style: TextStyle(
                          fontSize: AppTheme.tLabel,
                          color: AppTheme.brandBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: AppTheme.brandBright,
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              _PrimaryButton(
                label: '同意并继续',
                onTap: widget.onAccept,
              ),
              const SizedBox(height: AppTheme.s8),
              _GhostButton(
                label: '不同意',
                onTap: () {
                  // 不同意就退出：留在应用里也不能用，按系统方式收起来。
                  if (Platform.isAndroid) {
                    SystemNavigator.pop();
                  } else {
                    exit(0);
                  }
                },
              ),
              const SizedBox(height: AppTheme.s8),
              const Center(
                child: Text(
                  '不同意将无法使用本应用的传输功能',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.inkFaint,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.brandBright,
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        onTap: onTap,
        child: SizedBox(
          height: 50,
          width: double.infinity,
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GhostButton extends StatelessWidget {
  const _GhostButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      onTap: onTap,
      child: SizedBox(
        height: 50,
        width: double.infinity,
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 16,
              color: AppTheme.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}
