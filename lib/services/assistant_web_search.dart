import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

class AssistantSource {
  const AssistantSource(this.title, this.url, {this.snippet = ''});

  final String title;
  final Uri url;
  final String snippet;
}

class AssistantSearchResults {
  const AssistantSearchResults(this.provider, this.sources);

  final String provider;
  final List<AssistantSource> sources;
}

String addSearchRecency(String query, {DateTime? now}) {
  if (RegExp(r'\bafter:\d{4}-\d{2}-\d{2}\b', caseSensitive: false)
      .hasMatch(query)) return query;
  final lower = query.toLowerCase();
  final daysMatch = RegExp(r'\b(?:last|past|previous)\s+(\d{1,3})\s+days?\b')
      .firstMatch(lower);
  final days = daysMatch == null
      ? RegExp(r'\b(?:last|past|previous)\s+week\b').hasMatch(lower)
          ? 7
          : RegExp(r'\b(?:last|past|previous)\s+month\b').hasMatch(lower)
              ? 30
              : RegExp(r'\b(?:last|past|previous)\s+year\b').hasMatch(lower)
                  ? 365
                  : null
      : int.tryParse(daysMatch[1]!);
  if (days == null || days < 1) return query;
  final cutoff = (now ?? DateTime.now()).subtract(Duration(days: days));
  final date = '${cutoff.year.toString().padLeft(4, '0')}-'
      '${cutoff.month.toString().padLeft(2, '0')}-'
      '${cutoff.day.toString().padLeft(2, '0')}';
  final withoutWindow = query.replaceAll(
    RegExp(
        r'\b(?:published\s+)?(?:(?:in|from|over|during)\s+)?(?:the\s+)?(?:last|past|previous)\s+(?:\d{1,3}\s+days?|week|month|year)\b',
        caseSensitive: false),
    '',
  );
  return '${withoutWindow.trim()} after:$date';
}

List<AssistantSource> uniqueAssistantSources(
  Iterable<AssistantSource> sources, {
  int limit = 5,
}) {
  final unique = <AssistantSource>[];
  final urls = <String>{};
  for (final source in sources) {
    final url = source.url.replace(query: '', fragment: '').toString();
    if (!urls.add(url)) continue;
    final tokens = _titleTokens(source.title);
    final duplicate = unique.any((existing) {
      final other = _titleTokens(existing.title);
      if (tokens.isEmpty || other.isEmpty) return false;
      final overlap = tokens.intersection(other).length;
      return overlap / tokens.length >= .82 || overlap / other.length >= .82;
    });
    if (!duplicate) unique.add(source);
    if (unique.length >= limit) break;
  }
  return unique;
}

Set<String> _titleTokens(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'&amp;|&#\d+;'), ' ')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .split(RegExp(r'\s+'))
    .where((token) =>
        token.length > 2 &&
        !const {'and', 'the', 'for', 'with', 'from', 'into'}.contains(token))
    .toSet();

class AssistantWebSearch {
  AssistantWebSearch(this._client);

  final http.Client _client;

  Future<AssistantSearchResults> search(
    String query, {
    required bool news,
    String? braveKey,
  }) async {
    query = addSearchRecency(query);
    if (braveKey?.isNotEmpty == true) {
      return AssistantSearchResults(
        news ? 'Brave News' : 'Brave Search',
        uniqueAssistantSources(await _brave(query, news, braveKey!)),
      );
    }
    if (news) {
      return AssistantSearchResults(
          'Google News', uniqueAssistantSources(await _newsFeed(query)));
    }
    try {
      final sources = uniqueAssistantSources(await _duckDuckGo(query));
      if (sources.isNotEmpty) {
        return AssistantSearchResults('DuckDuckGo', sources);
      }
    } catch (_) {
      // Some networks challenge automated HTML search requests.
    }
    final current = uniqueAssistantSources(await _newsFeed(query));
    if (current.isNotEmpty) {
      return AssistantSearchResults('Google News', current);
    }
    return AssistantSearchResults(
        'Wikipedia', uniqueAssistantSources(await _wikipedia(query)));
  }

  Future<String?> weather(String city) async => (await forecast(city))?.text;

  Future<({String place, String text})?> forecast(String city) async {
    final cleaned = city.trim();
    final qualified = RegExp(
            r'^(.+?)(?:,\s*|\s+)(India|Pakistan|USA|United States|UK|United Kingdom|Canada|Australia)$',
            caseSensitive: false)
        .firstMatch(cleaned);
    var name = (qualified?[1] ?? cleaned.split(',').first).trim();
    final region = (qualified?[2] ??
            (cleaned.contains(',')
                ? cleaned.split(',').skip(1).join(',').trim()
                : ''))
        .toLowerCase();
    if (name.toLowerCase() == 'bangalore' &&
        (region.isEmpty || region == 'india')) {
      name = 'Bengaluru';
    }
    final places = jsonDecode(await _get(Uri.https(
            'geocoding-api.open-meteo.com',
            '/v1/search',
            {'name': name, 'count': '10', 'language': 'en', 'format': 'json'})))
        as Map;
    const regions = {'usa': 'us', 'uk': 'gb'};
    final wanted = regions[region] ?? region;
    final candidates = (places['results'] as List? ?? const [])
        .whereType<Map>()
        .where((candidate) =>
            candidate['latitude'] is num &&
            candidate['longitude'] is num &&
            (wanted.isEmpty ||
                [
                  candidate['admin1'],
                  candidate['country'],
                  candidate['country_code']
                ]
                    .whereType<String>()
                    .any((value) => value.toLowerCase() == wanted)))
        .toList();
    int rank(Map candidate) =>
        (candidate['name']?.toString().toLowerCase() == name.toLowerCase()
            ? 100000000
            : 0) +
        ((candidate['population'] as num?)?.toInt() ?? 0);
    candidates.sort((a, b) => rank(b).compareTo(rank(a)));
    final place = candidates.firstOrNull;
    if (place == null) return null;
    final forecast = jsonDecode(await _get(Uri.https(
      'api.open-meteo.com',
      '/v1/forecast',
      {
        'latitude': place['latitude'].toString(),
        'longitude': place['longitude'].toString(),
        'current': 'temperature_2m,apparent_temperature,weather_code',
        'daily':
            'temperature_2m_max,temperature_2m_min,precipitation_probability_max',
        'forecast_days': '1',
        'timezone': 'auto',
      },
    ))) as Map;
    final current = forecast['current'] as Map;
    final daily = forecast['daily'] as Map;
    final location = [place['name'], place['admin1'], place['country']]
        .whereType<String>()
        .toSet()
        .join(', ');
    final conditions = switch (current['weather_code']) {
      0 => 'clear',
      1 => 'mostly clear',
      2 => 'partly cloudy',
      3 => 'overcast',
      45 || 48 => 'fog',
      51 || 53 || 55 || 56 || 57 => 'drizzle',
      61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => 'rain',
      71 || 73 || 75 || 77 || 85 || 86 => 'snow',
      95 || 96 || 99 => 'thunderstorms',
      _ => 'conditions unavailable',
    };
    final high = (daily['temperature_2m_max'] as List).first;
    final low = (daily['temperature_2m_min'] as List).first;
    final rain = (daily['precipitation_probability_max'] as List).first;
    final text = '**$location** · ${current['temperature_2m']} °C, $conditions '
        '(feels like ${current['apparent_temperature']} °C).\n\n'
        'Today: high $high °C, low $low °C. '
        '${rain == null ? '' : 'Chance of precipitation: $rain%. '}'
        'Source: [Open-Meteo](https://open-meteo.com/en/docs).';
    return (place: location, text: text);
  }

  Future<String> _get(Uri uri, {Map<String, String> headers = const {}}) async {
    final response = await _client.get(uri, headers: headers).timeout(
          const Duration(seconds: 12),
        );
    if (response.statusCode != 200) {
      throw StateError('Search provider returned HTTP ${response.statusCode}.');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Future<List<AssistantSource>> _brave(
    String query,
    bool news,
    String key,
  ) async {
    final type = news ? 'news' : 'web';
    final body = await _get(
      Uri.https('api.search.brave.com', '/res/v1/$type/search', {
        'q': query,
        'count': '5',
      }),
      headers: {'X-Subscription-Token': key, 'Accept': 'application/json'},
    );
    final data = jsonDecode(body) as Map<String, dynamic>;
    final items = news ? data['results'] : (data['web'] as Map?)?['results'];
    return [
      for (final item in items as List? ?? const [])
        if (item is Map)
          if (_source(item['title'], item['url'], item['description'])
              case final source?)
            source,
    ];
  }

  Future<List<AssistantSource>> _newsFeed(String query) async {
    final body = await _get(
      Uri.https('news.google.com', '/rss/search', {'q': query}),
    );
    // Extract RSS scalar fields from each item before decoding HTML entities.
    final items = RegExp(r'<item>([\s\S]*?)</item>').allMatches(body);
    if (!body.contains('<rss')) {
      throw const FormatException('Invalid news feed.');
    }
    return [
      for (final item in items.take(5))
        if (_source(
          _field(item[1]!, 'title'),
          _field(item[1]!, 'link'),
          [_field(item[1]!, 'source'), _field(item[1]!, 'pubDate')]
              .where((part) => part.isNotEmpty)
              .join(' · '),
        )
            case final source?)
          source,
    ];
  }

  Future<List<AssistantSource>> _wikipedia(String query) async {
    final body = await _get(
      Uri.https('en.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': query,
        'srlimit': '5',
        'format': 'json',
      }),
      headers: {'User-Agent': 'Velion/1.0 Android article assistant'},
    );
    final data = jsonDecode(body) as Map<String, dynamic>;
    final items = (data['query'] as Map?)?['search'] as List? ?? const [];
    return [
      for (final item in items)
        if (item is Map && item['pageid'] is int)
          if (_source(
                  item['title'],
                  'https://en.wikipedia.org/?curid=${item['pageid']}',
                  item['snippet'])
              case final source?)
            source,
    ];
  }

  Future<List<AssistantSource>> _duckDuckGo(String query) async {
    final body = await _get(
      Uri.https('html.duckduckgo.com', '/html/', {'q': query}),
      headers: {
        'User-Agent': 'Mozilla/5.0 (compatible; Velion/1.0; Android)',
        'Accept': 'text/html',
      },
    );
    final document = html.parse(body);
    final sources = <AssistantSource>[];
    for (final result in document.querySelectorAll('.result')) {
      final anchor = result.querySelector('.result__a');
      final title = anchor?.text.trim() ?? '';
      final rawHref = anchor?.attributes['href'];
      if (rawHref == null || title.isEmpty) continue;
      final href = Uri.tryParse(rawHref);
      final redirected = Uri.tryParse(href?.queryParameters['uddg'] ?? '');
      final url = redirected ?? href;
      if (url == null) continue;
      final source = _source(
        title,
        url.toString(),
        result.querySelector('.result__snippet')?.text ?? '',
      );
      if (source != null) sources.add(source);
      if (sources.length == 5) break;
    }
    return sources;
  }

  String _field(String item, String tag) =>
      RegExp('<$tag(?: [^>]*)?>([\\s\\S]*?)</$tag>').firstMatch(item)?[1] ?? '';

  AssistantSource? _source(Object? title, Object? rawUrl, Object? snippet) {
    if (title is! String || rawUrl is! String) return null;
    final label = _plainText(title);
    final url = Uri.tryParse(_plainText(rawUrl));
    if (label.isEmpty ||
        url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return null;
    }
    return AssistantSource(label, url, snippet: _plainText(snippet ?? ''));
  }

  String _plainText(Object value) {
    final node = html.parseFragment(
      value.toString().replaceAll('<![CDATA[', '').replaceAll(']]>', ''),
    );
    return (node.text ?? '').trim();
  }
}
