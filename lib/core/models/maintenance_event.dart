/// Maintenance Event model
/// Represents a completed maintenance service event
class MaintenanceEvent {
  final String id;
  final String vehicleId; // Reference to the vehicle
  final String maintenanceItemId; // Reference to the maintenance item
  final String name; // Service name (e.g., "Oil Change")
  final DateTime serviceDate;
  final int odometerReading; // Odometer reading at time of service
  final double? cost; // Actual cost of the service
  final String? serviceProvider; // Where the service was performed
  final String? notes; // Additional notes about the service
  final List<String>? partsReplaced; // List of parts that were replaced
  final String? invoiceNumber; // Invoice or receipt number
  final List<String>? receiptImages; // Paths to receipt images
  final DateTime createdAt;
  final DateTime? updatedAt;

  MaintenanceEvent({
    required this.id,
    required this.vehicleId,
    required this.maintenanceItemId,
    required this.name,
    required this.serviceDate,
    required this.odometerReading,
    this.cost,
    this.serviceProvider,
    this.notes,
    this.partsReplaced,
    this.invoiceNumber,
    this.receiptImages,
    DateTime? createdAt,
    this.updatedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Create a MaintenanceEvent from JSON
  factory MaintenanceEvent.fromJson(Map<String, dynamic> json) {
    return MaintenanceEvent(
      id: json['id'] as String,
      vehicleId: json['vehicleId'] as String,
      maintenanceItemId: json['maintenanceItemId'] as String,
      name: json['name'] as String,
      serviceDate: DateTime.parse(json['serviceDate'] as String),
      odometerReading: json['odometerReading'] as int,
      cost: json['cost'] != null ? (json['cost'] as num).toDouble() : null,
      serviceProvider: json['serviceProvider'] as String?,
      notes: json['notes'] as String?,
      partsReplaced: json['partsReplaced'] != null
          ? List<String>.from(json['partsReplaced'] as List)
          : null,
      invoiceNumber: json['invoiceNumber'] as String?,
      receiptImages: json['receiptImages'] != null
          ? List<String>.from(json['receiptImages'] as List)
          : null,
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'] as String)
          : null,
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'] as String)
          : null,
    );
  }

  /// Convert MaintenanceEvent to JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicleId': vehicleId,
      'maintenanceItemId': maintenanceItemId,
      'name': name,
      'serviceDate': serviceDate.toIso8601String(),
      'odometerReading': odometerReading,
      'cost': cost,
      'serviceProvider': serviceProvider,
      'notes': notes,
      'partsReplaced': partsReplaced,
      'invoiceNumber': invoiceNumber,
      'receiptImages': receiptImages,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
    };
  }

  /// Get formatted cost string
  String get formattedCost {
    if (cost == null) return 'N/A';
    return '\$${cost!.toStringAsFixed(2)}';
  }

  /// Get formatted service date
  String get formattedDate {
    return '${serviceDate.month}/${serviceDate.day}/${serviceDate.year}';
  }

  /// Check if this event has receipts
  bool get hasReceipts => receiptImages != null && receiptImages!.isNotEmpty;

  /// Check if this event has parts information
  bool get hasPartsInfo =>
      partsReplaced != null && partsReplaced!.isNotEmpty;

  /// Create a copy with updated fields
  MaintenanceEvent copyWith({
    String? id,
    String? vehicleId,
    String? maintenanceItemId,
    String? name,
    DateTime? serviceDate,
    int? odometerReading,
    double? cost,
    String? serviceProvider,
    String? notes,
    List<String>? partsReplaced,
    String? invoiceNumber,
    List<String>? receiptImages,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return MaintenanceEvent(
      id: id ?? this.id,
      vehicleId: vehicleId ?? this.vehicleId,
      maintenanceItemId: maintenanceItemId ?? this.maintenanceItemId,
      name: name ?? this.name,
      serviceDate: serviceDate ?? this.serviceDate,
      odometerReading: odometerReading ?? this.odometerReading,
      cost: cost ?? this.cost,
      serviceProvider: serviceProvider ?? this.serviceProvider,
      notes: notes ?? this.notes,
      partsReplaced: partsReplaced ?? this.partsReplaced,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      receiptImages: receiptImages ?? this.receiptImages,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }
}
