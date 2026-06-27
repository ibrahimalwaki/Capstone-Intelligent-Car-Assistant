/// Service for getting brand logos based on vehicle make
/// Uses local logo assets from the car-logos-dataset
class VehicleImageService {
  /// Get brand logo asset path based on make
  /// Converts make name to slug format (lowercase, spaces to hyphens)
  /// Returns an asset path to a brand logo, or null if make is empty
  String? getBrandLogoAsset(String make) {
    if (make.isEmpty) return null;
    
    // Convert make name to slug format: lowercase, replace spaces with hyphens
    final slug = make.toLowerCase().trim().replaceAll(' ', '-').replaceAll('_', '-');
    
    // Use local asset path for optimized logos
    return 'assets/logos/optimized/$slug.png';
  }
  
  /// Get brand name for display (cleaned and formatted)
  String getBrandName(String make) {
    if (make.isEmpty) return 'Unknown';
    
    // Capitalize first letter of each word
    return make.split(' ').map((word) {
      if (word.isEmpty) return word;
      return word[0].toUpperCase() + word.substring(1).toLowerCase();
    }).join(' ');
  }
}

