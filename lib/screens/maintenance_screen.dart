import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'package:cai_app/core/services/ai_service.dart';
import 'package:cai_app/core/models/car.dart';
import 'package:cai_app/core/models/user_settings.dart';

class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key});

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  final Set<String> _expandedItems = {};
  final AiService _aiService = AiService();

  String _formatWholeNumber(double value) {
    final raw = value.toStringAsFixed(0);
    return raw.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (m) => ',',
    );
  }

  void _showAddServiceDialog(Car car) {
    final settings = context.read<SettingsService>().settings;
    final nameCtrl = TextEditingController();
    final intervalCtrl = TextEditingController(
      text: settings.convertDistance(10000).toStringAsFixed(0),
    );
    final lastMileageCtrl =
        TextEditingController(text: settings.convertDistance(car.mileage).toStringAsFixed(0));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add service'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Service name',
                  hintText: 'e.g. Transmission fluid',
                ),
                textCapitalization: TextCapitalization.words,
              ),
              TextField(
                controller: intervalCtrl,
                decoration: InputDecoration(
                  labelText: 'Interval (${context.read<SettingsService>().settings.distanceUnit})',
                ),
                keyboardType: TextInputType.number,
              ),
              TextField(
                controller: lastMileageCtrl,
                decoration: const InputDecoration(
                  labelText: 'Last done at mileage',
                ),
                keyboardType: TextInputType.number,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Enter a service name')),
                );
                return;
              }
              final intervalRaw = double.tryParse(intervalCtrl.text) ?? 0;
              final lastMiRaw = double.tryParse(lastMileageCtrl.text) ?? 0;
              final intervalKm = settings.toKilometers(intervalRaw);
              final lastMileageKm = settings.toKilometers(lastMiRaw);
              Navigator.pop(ctx);
              Provider.of<CarService>(context, listen: false).addScheduledService(
                car.id,
                name: name,
                intervalMiles: intervalKm,
                lastServiceMileage: lastMileageKm,
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _showMileageModeDialog(Car car, UserSettings settings) async {
    final carService = context.read<CarService>();
    final currentlyManual = carService.isManualMileageOverrideEnabled(car.id);
    final ctrl = TextEditingController(
      text: car.mileage > 0 ? settings.convertDistance(car.mileage).toStringAsFixed(0) : '',
    );
    var selectedMode = currentlyManual ? 'manual' : 'auto';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocalState) => AlertDialog(
          title: const Text('Mileage source'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedMode,
                decoration: const InputDecoration(labelText: 'Mode'),
                items: const [
                  DropdownMenuItem(value: 'manual', child: Text('Manual override')),
                  DropdownMenuItem(value: 'auto', child: Text('Auto (OBD)')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setLocalState(() => selectedMode = v);
                },
              ),
              if (selectedMode == 'manual')
                TextField(
                  controller: ctrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Mileage (${settings.distanceUnit})',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (selectedMode == 'auto') {
                  await carService.setManualMileageOverride(car.id, false);
                  if (ctx.mounted) Navigator.pop(ctx);
                  return;
                }
                final raw = double.tryParse(ctrl.text.trim());
                if (raw == null || raw < 0) return;
                final km = settings.toKilometers(raw);
                await carService.setManualMileageOverride(
                  car.id,
                  true,
                  mileageKm: km,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditServiceDialog(
    Car car,
    ScheduledService service,
    UserSettings settings,
    CarService carService,
  ) async {
    final intervalCtrl = TextEditingController(
      text: settings.convertDistance(service.intervalMiles).toStringAsFixed(0),
    );
    final lastMileageCtrl = TextEditingController(
      text: settings.convertDistance(service.lastServiceMileage).toStringAsFixed(0),
    );
    DateTime selectedDate = service.lastServiceDate;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocalState) => AlertDialog(
          title: Text('Edit ${service.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: intervalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Interval (${settings.distanceUnit})',
                  ),
                ),
                TextField(
                  controller: lastMileageCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Last done mileage (${settings.distanceUnit})',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.calendar_today, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Last done: ${selectedDate.toLocal().toString().split(' ')[0]}',
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: selectedDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime.now(),
                        );
                        if (picked != null) {
                          setLocalState(() => selectedDate = picked);
                        }
                      },
                      child: const Text('Change'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await carService.removeScheduledService(car.id, service.id);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Delete'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final intervalRaw = double.tryParse(intervalCtrl.text.trim());
                final lastRaw = double.tryParse(lastMileageCtrl.text.trim());
                if (intervalRaw == null || intervalRaw <= 0 || lastRaw == null || lastRaw < 0) {
                  return;
                }
                await carService.updateScheduledService(
                  car.id,
                  service.id,
                  intervalKm: settings.toKilometers(intervalRaw),
                  lastServiceMileageKm: settings.toKilometers(lastRaw),
                  lastServiceDate: selectedDate,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Service'),
      ),
      floatingActionButton: Consumer<CarService>(
        builder: (context, carService, _) {
          final car = carService.selectedCar;
          if (car == null) return const SizedBox.shrink();
          return FloatingActionButton.extended(
            onPressed: () => _showAddServiceDialog(car),
            icon: const Icon(Icons.add),
            label: const Text('Add service'),
          );
        },
      ),
      body: Consumer<CarService>(
        builder: (context, carService, child) {
          final selectedCar = carService.selectedCar;

          if (selectedCar == null) {
            return const Center(child: Text('No car selected.'));
          }

          final services = List<ScheduledService>.from(selectedCar.scheduledServices);
          final mileage = selectedCar.mileage;
          final settings = context.watch<SettingsService>().settings;
          final manualMileage = carService.isManualMileageOverrideEnabled(selectedCar.id);

          // Urgency order:
          // 1) overdue (most overdue first),
          // 2) highest progress first (orange near-due above blue),
          // 3) name as stable tie-break.
          services.sort((a, b) {
            final aInterval = a.intervalMiles <= 0 ? 1.0 : a.intervalMiles;
            final bInterval = b.intervalMiles <= 0 ? 1.0 : b.intervalMiles;
            final aDueAt = a.lastServiceMileage + aInterval;
            final bDueAt = b.lastServiceMileage + bInterval;
            final aRemaining = aDueAt - mileage;
            final bRemaining = bDueAt - mileage;
            final aOverdue = aRemaining < 0;
            final bOverdue = bRemaining < 0;

            if (aOverdue != bOverdue) return aOverdue ? -1 : 1;
            if (aOverdue && bOverdue) {
              // More overdue first (more negative remaining first).
              final overdueCmp = aRemaining.compareTo(bRemaining);
              if (overdueCmp != 0) return overdueCmp;
            }

            final aProgress = ((mileage - a.lastServiceMileage) / aInterval);
            final bProgress = ((mileage - b.lastServiceMileage) / bInterval);
            final progressCmp = bProgress.compareTo(aProgress);
            if (progressCmp != 0) return progressCmp;

            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

          return Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16.0),
                color: Theme.of(context).colorScheme.surface,
                child: Column(
                  children: [
                    Text(
                      'Current mileage',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 56,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Center(
                            child: Text(
                              mileage > 0
                                  ? '${_formatWholeNumber(settings.convertDistance(mileage))} ${settings.distanceUnit}'
                                  : 'N/A',
                              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              onPressed: () => _showMileageModeDialog(selectedCar, settings),
                              tooltip: manualMileage
                                  ? 'Edit mileage (Manual)'
                                  : 'Edit mileage (Auto)',
                              icon: const Icon(Icons.edit, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (mileage <= 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Mileage not available via OBD',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Colors.grey,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
                  itemCount: services.length,
                  itemBuilder: (context, index) {
                    final s = services[index];
                    final interval = s.intervalMiles <= 0 ? 1.0 : s.intervalMiles;
                    final driven = mileage - s.lastServiceMileage;
                    final progress = (driven / interval).clamp(0.0, 1.0);
                    final dueAt = s.lastServiceMileage + interval;
                    final milesRemaining = dueAt - mileage;
                    final overdue = milesRemaining < 0;

                    return _buildServiceCard(
                      context,
                      carService,
                      selectedCar,
                      s,
                      progress,
                      milesRemaining,
                      overdue,
                      settings,
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAiServiceExplanation(Car car, ScheduledService s, UserSettings settings) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _AiServiceSheet(
        aiService: _aiService,
        serviceName: s.name,
        make: car.make,
        model: car.model,
        year: car.year,
        intervalMiles: s.intervalMiles,
        distanceUnit: settings.distanceUnit,
      ),
    );
  }

  Widget _buildServiceCard(
    BuildContext context,
    CarService carService,
    Car car,
    ScheduledService s,
    double progress,
    double milesRemaining,
    bool overdue,
    UserSettings settings,
  ) {
    final expanded = _expandedItems.contains(s.id);

    return Card(
      margin: const EdgeInsets.only(bottom: 16.0),
      child: InkWell(
        onTap: () {
          setState(() {
            if (expanded) {
              _expandedItems.remove(s.id);
            } else {
              _expandedItems.add(s.id);
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.build_circle_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.auto_awesome),
                    tooltip: 'Ask AI',
                    onPressed: () => _showAiServiceExplanation(car, s, settings),
                  ),
                  IconButton(
                    icon: const Icon(Icons.check_circle),
                    onPressed: () {
                      carService.completeScheduledService(car.id, s.id);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('${s.name} marked complete')),
                        );
                      }
                    },
                    tooltip: 'Complete',
                    color: Colors.green,
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () =>
                        _showEditServiceDialog(car, s, settings, carService),
                    tooltip: 'Edit',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                overdue
                    ? '${settings.convertDistance(-milesRemaining).toStringAsFixed(0)} ${settings.distanceUnit} overdue'
                    : '${settings.convertDistance(milesRemaining).toStringAsFixed(0)} ${settings.distanceUnit} until due',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: overdue ? Colors.redAccent : null,
                    ),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                backgroundColor: Colors.grey[700],
                valueColor: AlwaysStoppedAnimation<Color>(
                  overdue
                      ? Colors.red
                      : progress > 0.85
                          ? Colors.orange
                          : Theme.of(context).colorScheme.primary,
                ),
              ),
              if (expanded) ...[
                const SizedBox(height: 16),
                const Divider(),
                Text(
                  'Last service: ${s.lastServiceDate.toLocal().toString().split(' ')[0]} @ ${settings.convertDistance(s.lastServiceMileage).toStringAsFixed(0)} ${settings.distanceUnit}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  'Interval: ${settings.convertDistance(s.intervalMiles).toStringAsFixed(0)} ${settings.distanceUnit}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AiServiceSheet extends StatefulWidget {
  final AiService aiService;
  final String serviceName;
  final String make;
  final String model;
  final int year;
  final double intervalMiles;
  final String distanceUnit;

  const _AiServiceSheet({
    required this.aiService,
    required this.serviceName,
    required this.make,
    required this.model,
    required this.year,
    required this.intervalMiles,
    required this.distanceUnit,
  });

  @override
  State<_AiServiceSheet> createState() => _AiServiceSheetState();
}

class _AiServiceSheetState extends State<_AiServiceSheet> {
  String? _explanation;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final text = await widget.aiService.explainService(
        serviceName: widget.serviceName,
        make: widget.make,
        model: widget.model,
        year: widget.year,
        intervalMiles: widget.intervalMiles,
        distanceUnit: widget.distanceUnit,
      );
      if (mounted) setState(() { _explanation = text; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI — ${widget.serviceName}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${widget.year} ${widget.make} ${widget.model}',
            style: TextStyle(color: Colors.grey[400], fontSize: 12),
          ),
          const Divider(height: 24),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_error != null)
            Text(_error!, style: const TextStyle(color: Colors.red))
          else
            Text(_explanation!, style: const TextStyle(height: 1.5)),
        ],
      ),
    );
  }
}
