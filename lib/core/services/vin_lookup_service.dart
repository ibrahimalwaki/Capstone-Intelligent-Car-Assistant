import 'dart:convert';
import 'package:http/http.dart' as http;

/// Service for looking up vehicle information by VIN
/// Uses the free NHTSA (National Highway Traffic Safety Administration) API
/// Falls back to mock data for known test VINs when API is unavailable
class VINLookupService {
  static const String _apiBaseUrl = 'https://vpic.nhtsa.dot.gov/api/vehicles';
  
  // Mock VIN data for simulation/testing (when API is unavailable)
  static const Map<String, Map<String, String>> _mockVINData = {
    '5N1AT2MK4FC824170': {
      'make': 'Nissan',
      'model': 'Rogue',
      'year': '2015',
      'manufacturer': 'Nissan North America',
      'vehicleType': 'SUV',
      'bodyClass': 'Sport Utility Vehicle (SUV)',
      'engineCylinders': '4',
      'displacement': '2.5',
      'fuelType': 'Gasoline',
    },
    '1HGBH41JXMN109186': {
      'make': 'Honda',
      'model': 'Accord',
      'year': '2021',
      'manufacturer': 'Honda of America',
      'vehicleType': 'Sedan',
      'bodyClass': 'Sedan/Saloon',
      'engineCylinders': '4',
      'displacement': '1.5',
      'fuelType': 'Gasoline',
    },
  };
  
  /// Look up vehicle information by VIN
  /// Returns a map with: make, model, year, manufacturer, etc.
  /// Returns null if lookup fails
  Future<Map<String, String>?> lookupVIN(String vin) async {
    // First, try the real API
    try {
      // NHTSA VIN decode API
      final url = Uri.parse('$_apiBaseUrl/decodevin/$vin?format=json');
      final response = await http.get(url).timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          throw Exception('VIN lookup timeout');
        },
      );
      
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        final results = data['Results'] as List<dynamic>?;
        
        if (results == null || results.isEmpty) {
          return _getMockData(vin);
        }
        
        // Parse results into a map
        final vehicleInfo = <String, String>{};
        for (final result in results) {
          final item = result as Map<String, dynamic>;
          final variable = item['Variable'] as String?;
          final value = item['Value'] as String?;
          
          if (variable != null && value != null && value.isNotEmpty && value != 'Not Applicable') {
            vehicleInfo[variable] = value;
          }
        }
        
        // Extract key information
        return {
          'make': vehicleInfo['Make'] ?? 'Unknown',
          'model': vehicleInfo['Model'] ?? 'Unknown',
          'year': vehicleInfo['Model Year'] ?? 'Unknown',
          'manufacturer': vehicleInfo['Manufacturer Name'] ?? 'Unknown',
          'vehicleType': vehicleInfo['Vehicle Type'] ?? 'Unknown',
          'bodyClass': vehicleInfo['Body Class'] ?? 'Unknown',
          'engineCylinders': vehicleInfo['Engine Number of Cylinders'] ?? 'Unknown',
          'displacement': vehicleInfo['Displacement (L)'] ?? 'Unknown',
          'fuelType': vehicleInfo['Fuel Type - Primary'] ?? 'Unknown',
        };
      }
      
      return _getMockData(vin);
    } catch (e) {
      // API failed (CORS, network, etc.) - use mock data
      print('VIN API lookup failed: $e - using mock data');
      return _getMockData(vin);
    }
  }
  
  /// Get mock data for known test VINs or decode VIN manually
  Map<String, String>? _getMockData(String vin) {
    // Check if we have specific mock data
    if (_mockVINData.containsKey(vin)) {
      return _mockVINData[vin];
    }
    
    // Try to decode VIN manually using WMI (World Manufacturer Identifier)
    if (vin.length >= 3) {
      final make = _decodeWMI(vin.substring(0, 3));
      if (make != null) {
        String? year;
        if (vin.length >= 10) {
          year = _decodeModelYear(vin[9]);
        }
        
        return {
          'make': make,
          'model': 'Unknown',
          'year': year ?? 'Unknown',
          'manufacturer': make,
          'vehicleType': 'Unknown',
          'bodyClass': 'Unknown',
          'engineCylinders': 'Unknown',
          'displacement': 'Unknown',
          'fuelType': 'Unknown',
        };
      }
    }
    
    return null;
  }
  
  /// Decode World Manufacturer Identifier to brand name
  String? _decodeWMI(String wmi) {
    final wmiMap = {
      // GM
      '1G1': 'Chevrolet', '1G2': 'Pontiac', '1GC': 'Chevrolet', '1GK': 'GMC',
      '2G1': 'Chevrolet', '3G1': 'Chevrolet',
      // Ford
      '1FA': 'Ford', '1FB': 'Ford', '1FC': 'Ford', '1FD': 'Ford', '1FM': 'Ford',
      '1FT': 'Ford', '2FA': 'Ford', '3FA': 'Ford',
      // Toyota
      'JT1': 'Toyota', 'JT2': 'Toyota', 'JT3': 'Toyota', 'JT4': 'Toyota',
      '4T1': 'Toyota', '4T3': 'Toyota', '5TD': 'Toyota', '5TF': 'Toyota',
      'JTD': 'Toyota', 'JTE': 'Toyota', 'JTM': 'Toyota',
      // Nissan
      'JN1': 'Nissan', 'JN6': 'Nissan', 'JN8': 'Nissan',
      '1N4': 'Nissan', '1N6': 'Nissan', '5N1': 'Nissan', '3N1': 'Nissan',
      // Honda
      'JHM': 'Honda', '1HG': 'Honda', '2HG': 'Honda', '5FN': 'Honda',
      '19X': 'Honda', '5J6': 'Honda',
      // Hyundai
      'KMH': 'Hyundai', '5NP': 'Hyundai', '5NM': 'Hyundai',
      // Kia
      'KNA': 'Kia', 'KND': 'Kia', '5XY': 'Kia',
      // BMW
      'WBA': 'BMW', 'WBS': 'BMW', '5UX': 'BMW',
      // Mercedes
      'WDB': 'Mercedes-Benz', 'WDC': 'Mercedes-Benz', '4JG': 'Mercedes-Benz',
      // Volkswagen
      'WVW': 'Volkswagen', '3VW': 'Volkswagen',
      // Audi
      'WAU': 'Audi', 'WA1': 'Audi',
      // Subaru
      'JF1': 'Subaru', 'JF2': 'Subaru', '4S3': 'Subaru', '4S4': 'Subaru',
      // Mazda
      'JM1': 'Mazda', 'JM3': 'Mazda', '1YV': 'Mazda',
      // Lexus
      'JTH': 'Lexus', 'JTJ': 'Lexus', '2T2': 'Lexus',
      // Acura
      '19U': 'Acura', 'JH4': 'Acura',
      // Infiniti
      'JNK': 'Infiniti', '5N1': 'Infiniti',
      // Jeep
      '1C4': 'Jeep', '1J4': 'Jeep', '1J8': 'Jeep',
      // Dodge/Ram
      '1B3': 'Dodge', '1D4': 'Dodge', '1D7': 'Dodge', '2D4': 'Dodge',
      '3C4': 'Dodge', '3D4': 'Dodge', '3C6': 'Ram',
      // Chrysler
      '1C3': 'Chrysler', '2C3': 'Chrysler',
      // Lincoln
      '1LN': 'Lincoln', '5LM': 'Lincoln',
      // Cadillac
      '1G6': 'Cadillac',
      // Buick
      '1G4': 'Buick',
      // Tesla
      '5YJ': 'Tesla',
      // Volvo
      'YV1': 'Volvo', 'YV4': 'Volvo',
      // Porsche
      'WP0': 'Porsche', 'WP1': 'Porsche',
      // Land Rover
      'SAL': 'Land Rover',
      // Jaguar
      'SAJ': 'Jaguar',
    };
    
    // Try exact match first
    if (wmiMap.containsKey(wmi.toUpperCase())) {
      return wmiMap[wmi.toUpperCase()];
    }
    
    // Try first 2 characters
    final wmi2 = wmi.substring(0, 2).toUpperCase();
    for (final entry in wmiMap.entries) {
      if (entry.key.startsWith(wmi2)) {
        return entry.value;
      }
    }
    
    return null;
  }
  
  /// Decode model year from VIN position 10
  String? _decodeModelYear(String yearChar) {
    final yearMap = {
      'A': '2010', 'B': '2011', 'C': '2012', 'D': '2013', 'E': '2014',
      'F': '2015', 'G': '2016', 'H': '2017', 'J': '2018', 'K': '2019',
      'L': '2020', 'M': '2021', 'N': '2022', 'P': '2023', 'R': '2024',
      'S': '2025', 'T': '2026', 'V': '2027', 'W': '2028', 'X': '2029',
      'Y': '2030',
      '1': '2001', '2': '2002', '3': '2003', '4': '2004', '5': '2005',
      '6': '2006', '7': '2007', '8': '2008', '9': '2009',
    };
    return yearMap[yearChar.toUpperCase()];
  }
  
  /// Get a formatted vehicle description (e.g., "2020 Nissan Altima")
  Future<String?> getVehicleDescription(String vin) async {
    final info = await lookupVIN(vin);
    if (info == null) return null;
    
    final year = info['year'] ?? '';
    final make = info['make'] ?? '';
    final model = info['model'] ?? '';
    
    if (year == 'Unknown' && make == 'Unknown' && model == 'Unknown') {
      return null;
    }
    
    return '$year $make $model'.trim();
  }
}

