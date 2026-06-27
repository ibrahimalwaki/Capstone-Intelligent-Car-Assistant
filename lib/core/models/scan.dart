/// Core data model for OBD2 scan results
class Scan {
  final String id;
  final DateTime timestamp;
  final Map<String, dynamic> codes;
  final String? description;

  Scan({
    required this.id,
    required this.timestamp,
    required this.codes,
    this.description,
  });

  // TODO: Add fromJson/toJson methods for serialization
}

