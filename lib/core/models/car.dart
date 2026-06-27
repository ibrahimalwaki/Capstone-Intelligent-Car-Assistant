class Car {
  final String id;
  final String make;
  final String model;
  final int year;
  final String vin;
  double fuelLevel;
  // Internal canonical unit is kilometers.
  double mileage;
  List<MaintenanceRecord> maintenanceRecords;
  List<ScheduledService> scheduledServices;

  Car({
    required this.id,
    required this.make,
    required this.model,
    required this.year,
    required this.vin,
    this.fuelLevel = 0.0,
    this.mileage = 0.0,
    this.maintenanceRecords = const [],
    this.scheduledServices = const [],
  });

  factory Car.fromJson(Map<String, dynamic> json) {
    return Car(
      id: json['id'],
      make: json['make'],
      model: json['model'],
      year: json['year'],
      vin: json['vin'],
      fuelLevel: (json['fuelLevel'] as num).toDouble(),
      mileage: (json['mileage'] as num).toDouble(),
      maintenanceRecords: (json['maintenanceRecords'] as List? ?? [])
          .map((i) => MaintenanceRecord.fromJson(i as Map<String, dynamic>))
          .toList(),
      scheduledServices: (json['scheduledServices'] as List? ?? [])
          .map((i) => ScheduledService.fromJson(i as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'make': make,
      'model': model,
      'year': year,
      'vin': vin,
      'fuelLevel': fuelLevel,
      'mileage': mileage,
      'maintenanceRecords': maintenanceRecords.map((e) => e.toJson()).toList(),
      'scheduledServices': scheduledServices.map((e) => e.toJson()).toList(),
    };
  }

  Car copyWith({
    String? id,
    String? make,
    String? model,
    int? year,
    String? vin,
    double? fuelLevel,
    double? mileage,
    List<MaintenanceRecord>? maintenanceRecords,
    List<ScheduledService>? scheduledServices,
  }) {
    return Car(
      id: id ?? this.id,
      make: make ?? this.make,
      model: model ?? this.model,
      year: year ?? this.year,
      vin: vin ?? this.vin,
      fuelLevel: fuelLevel ?? this.fuelLevel,
      mileage: mileage ?? this.mileage,
      maintenanceRecords: maintenanceRecords != null
          ? List<MaintenanceRecord>.from(maintenanceRecords)
          : List<MaintenanceRecord>.from(this.maintenanceRecords),
      scheduledServices: scheduledServices != null
          ? List<ScheduledService>.from(scheduledServices)
          : List<ScheduledService>.from(this.scheduledServices),
    );
  }
}

class ScheduledService {
  final String id;
  final String name;
  // Internal canonical unit is kilometers.
  final double intervalMiles;
  // Internal canonical unit is kilometers.
  final double lastServiceMileage;
  final DateTime lastServiceDate;
  // Migration marker: true means this entry already stores km values.
  final bool valuesInKm;

  ScheduledService({
    required this.id,
    required this.name,
    required this.intervalMiles,
    required this.lastServiceMileage,
    required this.lastServiceDate,
    this.valuesInKm = true,
  });

  factory ScheduledService.fromJson(Map<String, dynamic> json) {
    return ScheduledService(
      id: json['id'] as String,
      name: json['name'] as String,
      intervalMiles: (json['intervalMiles'] as num).toDouble(),
      lastServiceMileage: (json['lastServiceMileage'] as num).toDouble(),
      lastServiceDate: DateTime.parse(json['lastServiceDate'] as String),
      valuesInKm: json['valuesInKm'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'intervalMiles': intervalMiles,
      'lastServiceMileage': lastServiceMileage,
      'lastServiceDate': lastServiceDate.toIso8601String(),
      'valuesInKm': valuesInKm,
    };
  }

  ScheduledService copyWith({
    String? id,
    String? name,
    double? intervalMiles,
    double? lastServiceMileage,
    DateTime? lastServiceDate,
    bool? valuesInKm,
  }) {
    return ScheduledService(
      id: id ?? this.id,
      name: name ?? this.name,
      intervalMiles: intervalMiles ?? this.intervalMiles,
      lastServiceMileage: lastServiceMileage ?? this.lastServiceMileage,
      lastServiceDate: lastServiceDate ?? this.lastServiceDate,
      valuesInKm: valuesInKm ?? this.valuesInKm,
    );
  }
}

class MaintenanceRecord {
  final String id;
  final String serviceType;
  final DateTime date;
  final double mileage;
  final String notes;

  MaintenanceRecord({
    required this.id,
    required this.serviceType,
    required this.date,
    required this.mileage,
    this.notes = '',
  });

  factory MaintenanceRecord.fromJson(Map<String, dynamic> json) {
    return MaintenanceRecord(
      id: json['id'],
      serviceType: json['serviceType'],
      date: DateTime.parse(json['date']),
      mileage: (json['mileage'] as num).toDouble(),
      notes: json['notes'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'serviceType': serviceType,
      'date': date.toIso8601String(),
      'mileage': mileage,
      'notes': notes,
    };
  }
}
