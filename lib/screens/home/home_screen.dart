import 'package:flutter/material.dart';
import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:autopulse_ai/core/theme/app_text_styles.dart';
import 'package:autopulse_ai/core/widgets/brand_mark.dart';
import 'package:autopulse_ai/core/widgets/connection_sheet.dart';
import 'package:autopulse_ai/navigation/app_router.dart';
import 'package:autopulse_ai/services/obd/obd_controller.dart';
import 'package:autopulse_ai/screens/vehicle/vehicles_screen.dart';
import 'package:autopulse_ai/screens/history/recordings_screen.dart';
import 'package:autopulse_ai/repositories/obd_recording_repository.dart';
import 'package:autopulse_ai/services/recording_sync_service.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static final _compactButtonStyle = TextButton.styleFrom(
    backgroundColor: AppColors.primary.withValues(alpha: .12),
    foregroundColor: AppColors.primary,
    minimumSize: const Size(0, 36),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    textStyle: AppTextStyles.bodySmall.copyWith(fontWeight: FontWeight.w700),
  );

  void _history(BuildContext context) {
    final store = ObdController.instance.repository;
    if (store is! RecordingStore) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            RecordingsScreen(store: store, sync: RecordingSyncService.instance),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BrandMark(width: 92),
                    const Spacer(),
                    ListenableBuilder(
                      listenable: ObdController.instance,
                      builder: (_, _) => TextButton.icon(
                        style: _compactButtonStyle,
                        onPressed: () => showConnectionSheet(context),
                        icon: Icon(
                          ObdController.instance.isReady
                              ? Icons.bluetooth_connected
                              : Icons.bluetooth,
                          size: 17,
                        ),
                        label: Text(
                          ObdController.instance.isReady
                              ? 'Connected'
                              : 'Connect',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF203E4A), Color(0xFF101F2A)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 18, 10, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: ListenableBuilder(
                                listenable: ObdController.instance,
                                builder: (_, _) => Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'MY VEHICLE',
                                      style: AppTextStyles.labelSmall.copyWith(
                                        letterSpacing: 1.8,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      ObdController
                                          .instance
                                          .vehicle
                                          .fullDisplayName,
                                      style: AppTextStyles.titleLarge,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Change vehicle',
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const VehiclesScreen(),
                                ),
                              ),
                              icon: const Icon(
                                Icons.swap_horiz_rounded,
                                color: AppColors.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: Image.asset(
                              'assets/images/vehicle-photo.png',
                              fit: BoxFit.contain,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                        child: ListenableBuilder(
                          listenable: ObdController.instance,
                          builder: (_, _) => Row(
                            children: [
                              Icon(
                                Icons.circle,
                                size: 7,
                                color: ObdController.instance.isReady
                                    ? AppColors.success
                                    : AppColors.textTertiary,
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  ObdController.instance.isReady
                                      ? 'Receiving vehicle data'
                                      : 'Disconnected',
                                  style: AppTextStyles.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: ObdController.instance,
                  builder: (context, _) {
                    final obd = ObdController.instance;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FilledButton.icon(
                          onPressed: obd.recordingBusy || obd.isBusy
                              ? null
                              : obd.isRecording
                              ? obd.stopRecording
                              : obd.isReady
                              ? obd.startRecording
                              : () => showConnectionSheet(
                                  context,
                                  controller: obd,
                                ),
                          icon: Icon(
                            obd.isRecording
                                ? Icons.stop_rounded
                                : Icons.fiber_manual_record,
                            size: 18,
                          ),
                          label: Text(
                            obd.isRecording ? 'Stop recording' : 'Record drive',
                          ),
                        ),
                        if (obd.storageError case final error?)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              error,
                              style: const TextStyle(color: AppColors.danger),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 28),
                Text('Tools', style: AppTextStyles.titleLarge),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) => GridView.count(
                    crossAxisCount: constraints.maxWidth >= 650 ? 3 : 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    mainAxisExtent: 112,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      _action(
                        context,
                        'Live Monitor',
                        'See real-time readings',
                        Icons.speed_rounded,
                        () => Navigator.pushNamed(context, AppRouter.live),
                      ),
                      _action(
                        context,
                        'Diagnostics',
                        'Understand fault codes',
                        Icons.build_outlined,
                        () =>
                            Navigator.pushNamed(context, AppRouter.diagnostics),
                      ),
                      _action(
                        context,
                        'AI assistant',
                        'Ask about your vehicle',
                        Icons.auto_awesome_rounded,
                        () =>
                            Navigator.pushNamed(context, AppRouter.aiAssistant),
                      ),
                      _action(
                        context,
                        'Vehicle health',
                        'Sensor ranges and alerts',
                        Icons.favorite_border_rounded,
                        () => Navigator.pushNamed(
                          context,
                          AppRouter.vehicleHealth,
                        ),
                      ),
                      _action(
                        context,
                        'History',
                        'Revisit saved drives',
                        Icons.history_rounded,
                        () => _history(context),
                      ),
                      _action(
                        context,
                        'Drive report',
                        'Review your journey',
                        Icons.assessment_outlined,
                        () =>
                            Navigator.pushNamed(context, AppRouter.driveReport),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _action(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    VoidCallback onTap,
  ) {
    final radius = BorderRadius.circular(16);
    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        hoverColor: AppColors.primary.withValues(alpha: .24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, size: 23, color: AppColors.primary),
                  const Spacer(),
                  const Icon(
                    Icons.arrow_outward_rounded,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyles.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTextStyles.bodySmall.copyWith(fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
