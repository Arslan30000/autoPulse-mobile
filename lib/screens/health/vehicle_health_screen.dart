import 'package:autopulse_ai/core/theme/app_colors.dart';
import 'package:autopulse_ai/core/widgets/driving_context_card.dart';
import 'package:autopulse_ai/core/widgets/vehicle_health_overview.dart';
import 'package:autopulse_ai/navigation/app_router.dart';
import 'package:autopulse_ai/screens/vehicle/vehicles_screen.dart';
import 'package:autopulse_ai/services/driving_context/driving_context_controller.dart';
import 'package:autopulse_ai/services/obd/obd_controller.dart';
import 'package:flutter/material.dart';

class VehicleHealthScreen extends StatelessWidget {
  const VehicleHealthScreen({super.key, this.contextController});

  final DrivingContextController? contextController;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Vehicle Health')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Vehicle baseline',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (contextController == null)
                    ListenableBuilder(
                      listenable: ObdController.instance,
                      builder: (context, _) {
                        final car = ObdController.instance.vehicle;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.directions_car_outlined,
                              ),
                              title: Text(
                                car.id == null
                                    ? 'Select a car'
                                    : car.fullDisplayName,
                              ),
                              subtitle: const Text('Switch car profile'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const VehiclesScreen(),
                                ),
                              ),
                            ),
                            VehicleHealthOverview(vehicleId: car.id),
                          ],
                        );
                      },
                    )
                  else
                    const VehicleHealthOverview(vehicleId: null),
                  TextButton.icon(
                    onPressed: () =>
                        Navigator.pushNamed(context, AppRouter.healthHistory),
                    icon: const Icon(Icons.history),
                    label: const Text('View diagnostic history'),
                  ),
                  if (contextController != null)
                    DrivingContextCard(controller: contextController!)
                  else
                    ListenableBuilder(
                      listenable: ObdController.instance.drivingContext,
                      builder: (_, _) {
                        final controller =
                            ObdController.instance.drivingContext;
                        return controller.current.state.name == 'disconnected'
                            ? const SizedBox.shrink()
                            : DrivingContextCard(controller: controller);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
