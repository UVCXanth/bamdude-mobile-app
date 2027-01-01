part of 'shipping.dart';

// BamDude joins DrukArmy locality, region, postcode and pickup point with
// commas. Keep unrecognised addresses out of the carrier's city search.
String _fold(String? value) =>
    _text(value).toLowerCase().replaceAll(RegExp('[’ʼ]'), "'");

String _area(String value) =>
    _fold(value).replaceFirst(RegExp(r'\s+обл(?:асть|\.)?$'), '');

final _place = RegExp(
  r'^(місто|м\.|село|с\.|селище міського типу|смт\.?|селище|с-ще)\s+',
  caseSensitive: false,
);
String _placeType(String? value) => switch (_fold(value)) {
  'м.' => 'місто',
  'с.' => 'село',
  'смт.' || 'смт' => 'селище міського типу',
  'с-ще' => 'селище',
  final text => text,
};

final _point = RegExp(
  r'^(?:вантажне |поштове )?(відділення|поштомат)(?:\s+[^№:,]*)?\s*№\s*(\d+)(?=\s|[:,.(]|$)',
  caseSensitive: false,
);

({String city, String area, String type, String branch, String number})
_address(String details) {
  final fields = _text(details).split(',').map((s) => s.trim()).toList();
  final point = fields.map(_point.firstMatch).nonNulls.singleOrNull;
  final prefix = _place.firstMatch(fields.first);
  final name = fields.first.substring(prefix?.end ?? 0).trim();
  final region = fields.elementAtOrNull(1) ?? '';
  final hasRegion =
      region.isNotEmpty &&
      !RegExp(r'^\d{5}$').hasMatch(region) &&
      !_point.hasMatch(region);
  final valid = RegExp(r"^[А-Яа-яІіЇїЄєҐґ’ʼ'\- ]{2,100}$");
  return (
    city:
        valid.hasMatch(name) &&
            (prefix != null || fields.length > 1) &&
            !name.toLowerCase().contains('область')
        ? name
        : '',
    area: hasRegion ? _area(region) : '',
    type: _placeType(prefix?.group(1)),
    branch: _fold(point?.group(1)),
    number: point?.group(2) ?? '',
  );
}

bool _cityMatches(String details, String title) {
  final from = _address(details);
  final fields = title.split(',');
  return from.city.isNotEmpty &&
      _fold(fields.first) == _fold(from.city) &&
      (from.area.isEmpty ||
          from.area == _area(fields.elementAtOrNull(1) ?? '')) &&
      (from.type.isEmpty || from.type == _placeType(fields.last));
}

bool _branchMatches(String details, String title) {
  final from = _address(details);
  final found = _point.firstMatch(_text(title));
  return found != null &&
      from.number == found.group(2) &&
      from.branch == _fold(found.group(1));
}

Future<List<Json>> _entries(
  BamDude api,
  String kind,
  String? parent,
  String term,
  int page,
  Active active,
) async {
  final rows = asRows(
    await api.postPath('$_np/directory', {
      'kind': kind,
      'query': kind == 'contacts' ? '' : term.trim(),
      'parent': parent,
      'page': page,
    }, active: active),
  );
  if (rows.any(
    (r) =>
        r['ref'] is! String ||
        _text(r['ref']).isEmpty ||
        r['name'] is! String ||
        (kind == 'branches' && r['city'] != parent) ||
        (r['phone'] != null && r['phone'] is! String),
  )) {
    throw changed;
  }
  return rows;
}

class _Directory extends StatefulWidget {
  const _Directory({
    required this.api,
    required this.kind,
    required this.label,
    required this.term,
    required this.matches,
    this.initial,
    this.parent,
    required this.active,
  });
  final String kind, label, term;
  final String? parent;
  final List<Json>? initial;
  final bool Function(Json) matches;
  final BamDude api;
  final Active active;
  @override
  State<_Directory> createState() => _DirectoryState();
}

class _DirectoryState extends State<_Directory> {
  late String term = widget.term;
  bool busy = false;
  String? error;
  List<Json> rows = [];
  int page = 1;
  int revision = 0;
  Timer? debounce;

  bool get canSearch =>
      !['cities', 'recipients'].contains(widget.kind) ||
      term.trim().length >= 2;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null && widget.initial!.isNotEmpty) {
      rows = widget.initial!;
    } else if (canSearch && widget.active()) {
      unawaited(find(1));
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  Future<void> find(int n) async {
    debounce?.cancel();
    if (!mounted || !widget.active() || !canSearch || busy) return;
    final request = ++revision;
    bool current() => mounted && widget.active() && revision == request;
    setState(() {
      busy = true;
      rows = [];
      error = null;
    });
    try {
      final result = await _entries(
        widget.api,
        widget.kind,
        widget.parent,
        term,
        n,
        current,
      );
      if (!current()) return;
      rows = result;
      page = n;
      if (rows.isEmpty) error = tr.parcelNoMatches;
    } catch (_) {
      if (current()) error = tr.parcelLookupFailed;
    } finally {
      if (mounted && revision == request) setState(() => busy = false);
    }
  }

  void search() {
    FocusScope.of(context).unfocus();
    find(1);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.label),
    content: SizedBox(
      width: 380,
      height: 350,
      child: Column(
        children: [
          if (widget.kind != 'contacts')
            TextFormField(
              initialValue: term,
              maxLength: 100,
              enableSuggestions: false,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              onFieldSubmitted: (_) => search(),
              onChanged: (v) {
                debounce?.cancel();
                setState(() {
                  revision++;
                  busy = false;
                  term = v;
                  rows = [];
                  page = 1;
                  error = null;
                });
                if (canSearch) {
                  debounce = Timer(
                    const Duration(milliseconds: 450),
                    () => find(1),
                  );
                }
              },
              decoration: InputDecoration(
                labelText: tr.parcelLookup,
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: tr.parcelLookup,
                  onPressed: canSearch && !busy ? search : null,
                  icon: const Icon(Icons.search),
                ),
              ),
            )
          else if (error != null)
            TextButton(
              onPressed: busy ? null : search,
              child: Text(tr.parcelLookup),
            ),
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (error != null) Text(error!),
                if (rows.length >= 50) Text(tr.parcelMoreChoices),
                for (final r in rows)
                  ListTile(
                    title: Text(r['name']),
                    subtitle: Text(
                      _join([
                        r['phone'],
                        if (widget.matches(r))
                          switch (widget.kind) {
                            'recipients' => tr.parcelNameMatch,
                            'contacts' => tr.parcelPhoneMatch,
                            _ => tr.parcelLocationMatch,
                          },
                      ]),
                    ),
                    onTap: widget.active()
                        ? () {
                            FocusScope.of(context).unfocus();
                            Navigator.pop(context, r);
                          }
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (page > 1)
        IconButton(
          onPressed: busy ? null : () => find(page - 1),
          icon: const Icon(Icons.chevron_left),
        ),
      if (rows.length >= 50 && page < 1000)
        IconButton(
          onPressed: () => find(page + 1),
          icon: const Icon(Icons.chevron_right),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.msgBack),
      ),
    ],
  );
}
