/// Result of an OBD-II DTC request (e.g. Mode 03 stored, Mode 07 pending).
class ObdDtcScanResult {
  ObdDtcScanResult({
    required this.codes,
    required this.success,
    this.error,
    this.rawResponse,
    this.source,
  });

  final List<String> codes;
  final bool success;
  final String? error;
  final String? rawResponse;

  /// Stored vs pending when applicable; null for generic failures.
  final DtcScanSource? source;

  Map<String, dynamic> toMap() => {
        'codes': codes,
        'success': success,
        'error': error,
        'rawResponse': rawResponse,
        if (source != null) 'source': source!.name,
      };
}

class ObdCodeWithSources {
  ObdCodeWithSources({
    required this.code,
    required this.sources,
  });

  final String code;
  final Set<DtcScanSource> sources;

  Map<String, dynamic> toMap() => {
        'code': code,
        'sources': sources.map((s) => s.name).toList(),
      };
}

/// Combined diagnostic scan result across multiple OBD modes.
class ObdFullScanResult {
  ObdFullScanResult({
    required this.stored,
    required this.pending,
    required this.permanent,
    required this.codesWithSources,
    this.freezeFrameRaw,
    this.freezeFrameBytes = const [],
    this.vin,
    this.mileage,
    required this.success,
    this.error,
  });

  final ObdDtcScanResult stored;
  final ObdDtcScanResult pending;
  final ObdDtcScanResult permanent;
  final List<ObdCodeWithSources> codesWithSources;
  final String? freezeFrameRaw;
  final List<int> freezeFrameBytes;
  final String? vin;
  final double? mileage;
  final bool success;
  final String? error;

  List<String> get combinedCodes => codesWithSources.map((e) => e.code).toList();

  Map<String, List<String>> get sourcesByCode => {
        for (final item in codesWithSources)
          item.code: item.sources.map((s) => s.name).toList(),
      };

  Map<String, dynamic> toMap() => {
        'success': success,
        'error': error,
        'codes': combinedCodes,
        'storedCodes': stored.codes,
        'pendingCodes': pending.codes,
        'permanentCodes': permanent.codes,
        'sourcesByCode': sourcesByCode,
        'freezeFrameRaw': freezeFrameRaw,
        'freezeFrameBytes': freezeFrameBytes,
        if (vin != null) 'vin': vin,
        if (mileage != null) 'mileage': mileage,
      };
}

enum DtcScanSource { stored, pending, permanent }
