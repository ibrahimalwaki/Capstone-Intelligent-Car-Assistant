import 'dart:convert';
import 'package:http/http.dart' as http;

class AiService {
  static const String _apiKey = String.fromEnvironment('GROQ_API_KEY', defaultValue: '');
  static const String _endpoint = 'https://api.groq.com/openai/v1/chat/completions';
  static const String _model = 'llama-3.1-8b-instant';

  bool get isConfigured => _apiKey.isNotEmpty;

  Future<String> _call(String prompt, {int maxTokens = 300}) async {
    final response = await http.post(
      Uri.parse(_endpoint),
      headers: {
        'Authorization': 'Bearer $_apiKey',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': _model,
        'messages': [
          {'role': 'user', 'content': prompt}
        ],
        'max_tokens': maxTokens,
        'temperature': 0.3,
      }),
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      throw Exception('AI service returned ${response.statusCode}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return data['choices'][0]['message']['content'] as String;
  }

  /// Explain a DTC code in plain English tailored to the specific car.
  Future<String> explainDtc({
    required String code,
    required String description,
    required String make,
    required String model,
    required int year,
  }) =>
      _call(
        'You are an automotive expert. A $year $make $model has triggered '
        'diagnostic trouble code $code ($description). '
        'In 3-4 sentences explain: what this code means for this specific vehicle, '
        'the most likely causes, and whether the driver should stop immediately or '
        'can wait. Use plain language a non-mechanic can understand.',
      );

  /// General-purpose chat for the AI chat screen.
  Future<String> chat(String prompt) => _call(prompt);

  /// Explain what a maintenance service is and why it matters.
  Future<String> explainService({
    required String serviceName,
    required String make,
    required String model,
    required int year,
    required double intervalMiles,
    required String distanceUnit,
  }) =>
      _call(
        'You are an automotive expert. Explain to a non-mechanic what "$serviceName" '
        'is, why it matters for a $year $make $model, and what happens if it is skipped. '
        'The service interval is every ${intervalMiles.toStringAsFixed(0)} $distanceUnit. '
        'Keep the answer to 3-4 sentences, plain and practical.',
        maxTokens: 200,
      );
}
