import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_controller.dart';
import '../theme/app_palette.dart';
import 'garmin_transfer_page.dart';
import 'home_page.dart';

enum _UsageMode { phone, garmin }

const _modeAccentBlue = AppPalette.accent;

/// The entry screen only selects a destination; monitoring and transfer keep
/// using their existing pages and shared AppController.
class UsageModeSelectionPage extends StatefulWidget {
  const UsageModeSelectionPage({super.key, this.recommendIOS26});

  final bool? recommendIOS26;

  @override
  State<UsageModeSelectionPage> createState() => _UsageModeSelectionPageState();
}

class _UsageModeSelectionPageState extends State<UsageModeSelectionPage> {
  _UsageMode _selectedMode = _UsageMode.phone;

  void _openSelectedMode() {
    final destination = _selectedMode == _UsageMode.phone
        ? const HomePage()
        : const GarminTransferPage();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => destination),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final recommendIOS26 = widget.recommendIOS26 ??
        context.select<AppController, bool>(
          (controller) => controller.recommendIOS26,
        );
    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 440,
                  minHeight: constraints.maxHeight,
                ),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                    child: Column(
                      children: [
                        Text(
                          'ARGUS',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: AppPalette.navy,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: 32),
                        Text(
                          'どちらで利用しますか？',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: AppPalette.text,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'ご利用のデバイスを選択してください。\n選択後、次の画面に進みます。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w400,
                            height: 1.5,
                          ),
                        ),
                        if (recommendIOS26) ...[
                          const SizedBox(height: 16),
                          Text(
                            'iOS 26以上を推奨します。現在のiOSでは、1分間停止後に画面ロック中や消音時に警告音が鳴らない場合があります。',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.error,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                        const SizedBox(height: 34),
                        _ModeChoiceCard(
                          key: const Key('phoneModeChoice'),
                          selected: _selectedMode == _UsageMode.phone,
                          icon: Icons.smartphone_outlined,
                          title: 'スマホで利用',
                          description: 'これまでどおりスマホで\nエリアを監視します。',
                          onTap: () => setState(
                            () => _selectedMode = _UsageMode.phone,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _ModeChoiceCard(
                          key: const Key('garminModeChoice'),
                          selected: _selectedMode == _UsageMode.garmin,
                          icon: Icons.watch_outlined,
                          title: 'GARMINだけで利用\n（試験機能）',
                          description:
                              '時計用ARGUS Data Fieldを導入し、\nスマホから境界データを送信します。',
                          onTap: () => setState(
                            () => _selectedMode = _UsageMode.garmin,
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(height: 32),
                        SizedBox(
                          width: double.infinity,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 54),
                            child: FilledButton(
                              key: const Key('usageModeNextButton'),
                              onPressed: _openSelectedMode,
                              style: FilledButton.styleFrom(
                                backgroundColor: _modeAccentBlue,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text('次へ'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeChoiceCard extends StatelessWidget {
  const _ModeChoiceCard({
    super.key,
    required this.selected,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: title.replaceAll('\n', ''),
      child: Material(
        color:
            selected ? AppPalette.selectedSurface : AppPalette.neutralSurface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 112),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 23,
                  color: selected
                      ? _modeAccentBlue
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Icon(icon, size: 36, color: AppPalette.navy),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: AppPalette.text,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
