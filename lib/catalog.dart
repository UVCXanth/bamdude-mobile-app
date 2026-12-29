import 'language.dart';

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:collection/collection.dart';

import 'actions.dart';
import 'bamdude.dart';
import 'stock.dart';
import 'main.dart' show mint, dim, amber, panel;

class CatalogPage extends StatefulWidget {
  const CatalogPage(this.api, {super.key});
  final BamDude api;
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

typedef _Paths = Map<int, List<Json>>;

class _CatalogPageState extends State<CatalogPage> {
  bool library = true;
  final input = TextEditingController();
  String query = '';
  int page = 1, beforeSearch = 1;
  List<Json> trail = [];
  int? get folder => trail.lastOrNull?['id'];
  bool get searching => query.isNotEmpty;
  bool get canGoUp => searching || (library && trail.isNotEmpty);
  final thumbs = <(bool, int), Future<Uint8List>>{};
  Future<_Paths>? tree;
  late Future<(_Paths, Json)> data = fetch();

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<_Paths> folders() async {
    final _Paths paths = {};
    void visit(List<Json> nodes, List<Json> parents) {
      nodes.sort(
        (a, b) => compareNatural(
          a['name'].toString().toLowerCase(),
          b['name'].toString().toLowerCase(),
        ),
      );
      for (final node in nodes) {
        final path = [...parents, node];
        paths[node['id']] = path;
        visit(asRows(node['children'] ?? []), path);
      }
    }

    visit(await widget.api.libraryFolders(), []);
    return paths;
  }

  Future<(_Paths, Json)> fetch() async {
    final files = widget.api.catalog(
      library,
      page,
      query,
      folderId: library ? folder : null,
    );
    if (!library) return (<int, List<Json>>{}, await files);
    final values = await Future.wait<Object>([tree ??= folders(), files]);
    return (values.first as _Paths, values.last as Json);
  }

  void load({int number = 1, bool refresh = false}) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (refresh) tree = null;
      page = number;
      thumbs.clear();
      data = fetch();
    });
  }

  void browse(List<Json> path) {
    trail = path;
    input.clear();
    query = '';
    load();
  }

  void search() {
    final text = input.text.trim();
    if (!searching) beforeSearch = page;
    query = text;
    if (!searching) input.clear();
    load(number: searching ? 1 : beforeSearch);
  }

  void back() {
    if (searching) {
      input.clear();
      search();
    } else if (trail.isNotEmpty) {
      browse(trail.sublist(0, trail.length - 1));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !canGoUp,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && canGoUp) back();
    },
    child: Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        leading: canGoUp
            ? tool(
                searching ? tr.msgCloseSearch : tr.msgUpOneLevel,
                Icons.arrow_back,
                back,
              )
            : null,
        title: Text(tr.msgFiles),
        actions: [
          tool(
            tr.msgRefresh,
            Icons.refresh,
            () => load(number: page, refresh: true),
          ),
        ],
      ),
      body: Column(
        children: [
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: true, label: Text(tr.msgLibrary)),
              ButtonSegment(value: false, label: Text(tr.msgArchive)),
            ],
            selected: {library},
            onSelectionChanged: (v) {
              if (library == v.single) return;
              library = v.single;
              browse(trail);
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: TextField(
              controller: input,
              onSubmitted: (_) => search(),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: library
                    ? tr.msgSearchEntireLibrary
                    : tr.msgSearchArchive,
                hintStyle: const TextStyle(fontSize: 14, color: dim),
                isDense: true,
                filled: true,
                fillColor: panel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                prefixIcon: tool(tr.msgSearch, Icons.search, search),
                suffixIcon: ValueListenableBuilder(
                  valueListenable: input,
                  builder: (_, v, _) => v.text.isEmpty && !searching
                      ? const SizedBox.shrink()
                      : tool(tr.msgClearSearch, Icons.clear, () {
                          input.clear();
                          if (searching) search();
                        }),
                ),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: data,
              builder: (ctx, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (s.hasError) {
                  return problem(
                    s.error!,
                    () => load(number: page, refresh: true),
                  );
                }
                final (paths, result) = s.data!;
                if (library && folder != null && !paths.containsKey(folder)) {
                  return Center(
                    child: TextButton(
                      onPressed: () => browse([]),
                      child: Text(tr.msgFolderUnavailableBackToLibrary),
                    ),
                  );
                }
                final rows = asRows(result[library ? 'items' : 'data']);
                final meta = result['meta'] as Json;
                final dirs = paths.values
                    .where(
                      (path) => searching
                          ? path.last['name'].toString().toLowerCase().contains(
                              query.toLowerCase(),
                            )
                          : (path.length == 1
                                    ? null
                                    : path[path.length - 2]['id']) ==
                                folder,
                    )
                    .toList();
                return Column(
                  children: [
                    if (library && !searching) crumbs(paths[folder] ?? []),
                    if (searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            tr.msgSearch148((query).toString()),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: dim),
                          ),
                        ),
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, size) {
                          final split = size.maxWidth >= 720 && dirs.isNotEmpty;
                          final key = (library, folder, page, query);
                          final files = listing(
                            key,
                            paths,
                            split ? [] : dirs,
                            rows,
                            meta,
                          );
                          if (!split) return files;
                          return Row(
                            children: [
                              SizedBox(
                                width: 250,
                                child: ListView.builder(
                                  key: PageStorageKey(('folders', key)),
                                  padding: const EdgeInsets.only(bottom: 110),
                                  itemCount: dirs.length + 1,
                                  itemBuilder: (_, i) => i == 0
                                      ? section(tr.msgFolders, dirs.length)
                                      : directory(dirs[i - 1]),
                                ),
                              ),
                              const VerticalDivider(width: 1),
                              Expanded(child: files),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget crumbs(List<Json> path) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      key: ValueKey(folder),
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          TextButton.icon(
            icon: const Icon(Icons.home_outlined, size: 20),
            onPressed: path.isEmpty ? null : () => browse([]),
            label: Text(tr.msgRoot),
          ),
          for (final (i, node) in path.indexed) ...[
            const Icon(Icons.chevron_right, size: 17, color: dim),
            if (i == path.length - 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  node['name'],
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              )
            else
              TextButton(
                onPressed: () => browse(path.take(i + 1).toList()),
                child: Text(node['name']),
              ),
          ],
        ],
      ),
    ),
  );

  Widget section(String title, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 10, 14, 6),
    child: Text(
      '$title · $count',
      style: const TextStyle(
        fontSize: 13,
        color: dim,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  String location(List<Json> path) =>
      path.isEmpty ? tr.msgRoot : path.map((p) => p['name']).join(' › ');

  Widget directory(List<Json> path) {
    final node = path.last;
    final children = (node['children'] as List?)?.length ?? 0;
    return ListTile(
      key: ValueKey('folder-${node["id"]}'),
      leading: const Icon(Icons.folder_outlined, color: mint, size: 28),
      title: Text(node['name'], maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: searching
          ? Text(
              location(path.take(path.length - 1).toList()),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: dim),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (children > 0) ...[
            const Icon(Icons.folder_outlined, size: 15, color: dim),
            Text(' $children  ', style: const TextStyle(color: dim)),
          ],
          if (node['file_count'] != null) ...[
            const Icon(Icons.insert_drive_file_outlined, size: 15, color: dim),
            Text(' ${node["file_count"]}', style: const TextStyle(color: dim)),
          ],
          const Icon(Icons.chevron_right, size: 20, color: dim),
        ],
      ),
      onTap: () => browse(path),
    );
  }

  Widget listing(
    Object key,
    _Paths paths,
    List<List<Json>> dirs,
    List<Json> rows,
    Json meta,
  ) {
    final pages = meta['last_page'] as int;
    final folders = dirs.isNotEmpty && page == 1 ? dirs.length + 1 : 0;
    final total = meta['total'] as int;
    if (folders == 0 && rows.isEmpty && page == 1) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Text(
            searching
                ? tr.msgNoResults
                : library
                ? tr.msgNoFilesInThisFolder
                : tr.msgArchiveIsEmpty,
            textAlign: TextAlign.center,
            style: const TextStyle(color: dim),
          ),
        ),
      );
    }
    return ListView.builder(
      key: PageStorageKey(('files', key)),
      padding: const EdgeInsets.only(bottom: 110),
      itemCount:
          folders +
          (total > 0 || page > 1 ? 1 : 0) +
          rows.length +
          (pages > 1 || page > 1 ? 1 : 0),
      itemBuilder: (_, i) {
        if (i < folders) {
          return i == 0
              ? section(tr.msgFolders, dirs.length)
              : directory(dirs[i - 1]);
        }
        if (i == folders) return section(tr.msgFiles, total);
        final n = i - folders - 1;
        if (n == rows.length) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              tool(
                tr.msgPreviousPage,
                Icons.chevron_left,
                page == 1 ? null : () => load(number: page - 1),
              ),
              Text('$page / $pages'),
              tool(
                tr.msgNextPage,
                Icons.chevron_right,
                page >= pages ? null : () => load(number: page + 1),
              ),
            ],
          );
        }
        return fileTile(rows[n], paths);
      },
    );
  }

  Widget fileTile(Json file, _Paths paths) {
    final info = detailsLine(file);
    final loc = paths[file['folder_id']];
    return ListTile(
      leading: SizedBox.square(
        dimension: 48,
        child: file['thumbnail_path'] == null
            ? const Icon(Icons.layers_outlined)
            : FutureBuilder(
                future: thumbs.putIfAbsent((
                  library,
                  file['id'],
                ), () => widget.api.thumb(library, file['id'])),
                builder: (_, t) => t.hasData
                    ? Image.memory(
                        t.data!,
                        cacheWidth: 140,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.layers_outlined),
                      )
                    : const Icon(Icons.layers_outlined),
              ),
      ),
      title: Text(
        sourceName(file),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (searching && library)
            file['folder_id'] != null && loc == null
                ? tr.msgFolderUnavailable
                : location(loc ?? []),
          if (info.isNotEmpty) info,
        ].join('\n'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: dim),
      ),
      trailing: const Icon(Icons.playlist_add, color: mint),
      onTap: () {
        final lib = library;
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => Dispatch(widget.api, file, lib)),
        );
      },
    );
  }
}

String? shortage(num? need, List<Json> links) {
  if (need == null || need <= 0 || links.length != 1) return null;
  final left = available(links.single['spool']);
  return left != null && left < need
      ? tr.msgShortByGGAvailable(
          ((need - left).ceil()).toString(),
          (left.floor()).toString(),
        )
      : null;
}

class Dispatch extends StatefulWidget {
  const Dispatch(this.api, this.file, this.lib, {super.key});
  final BamDude api;
  final Json file;
  final bool lib;
  @override
  State<Dispatch> createState() => _DispatchState();
}

class _DispatchState extends State<Dispatch> {
  final chosen = <int>{};
  int copies = 1;
  int? index;
  bool manual = true, auto = false, ams = false, autoAms = true;
  String? failure;
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  late Future<(Json, List<Json>, List<Json>?)> data = read();
  Future<(Json, List<Json>, List<Json>?)> read() async {
    final meta = await widget.api.plates(widget.lib, widget.file['id']);
    final queues = await widget.api.queues();
    // A failed preview must not block AutoQueue. Direct dispatch rechecks
    // the mode and refuses a swap that was not shown at confirmation.
    var swapIds = <int>{};
    try {
      swapIds = await widget.api.swapPrinters();
    } catch (_) {}
    final targets = [
      for (final q in queues)
        {...q, 'swap_mode_enabled': swapIds.contains(q['printer_id'])},
    ];
    targets.sort(
      (a, b) => compareNatural(a['printer_name'], b['printer_name']),
    );
    List<Json>? links;
    try {
      final i = await widget.api.inventory();
      final spools = {for (final e in i.spools) e['id']: e};
      links = [
        for (final l in i.links)
          {
            ...l,
            'spool': spools[l[i.remote ? 'spoolman_spool_id' : 'spool_id']],
          },
      ];
    } catch (_) {}
    return (meta, targets, links);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr.msgAddToQueue)),
    body: FutureBuilder(
      future: data,
      builder: (ctx, s) {
        if (s.hasError) {
          return problem(
            s.error!,
            () => setState(() {
              chosen.clear();
              index = null;
              data = read();
            }),
          );
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final (meta, queues, links) = s.data!;
        final profile = {
          ...widget.file,
          'embedded_printer': meta['embedded_printer'],
        };
        final conflict = profileConflict(profile);
        final unknown = profileModel(profile).isEmpty;
        final plates = asRows(meta['plates']);
        final plate =
            plates.firstWhereOrNull((e) => e['index'] == index) ??
            plates.firstOrNull;
        final selected = auto
            ? <Json>[]
            : queues.where((q) => chosen.contains(q['id'])).toList();
        final ok = plate != null && sliced(meta, plate);
        final grams = plate?['filament_used_grams'] as num?;
        final need = grams == null ? null : grams * copies;
        List<Json> ext(Json q) =>
            links
                ?.where(
                  (l) =>
                      l['printer_id'] == q['printer_id'] && l['ams_id'] == 255,
                )
                .toList() ??
            [];
        String? warning(Json q) => ams ? null : shortage(need, ext(q));
        String supply(Json q) {
          final list = ext(q);
          final left = list.length == 1
              ? available(list.single['spool'])
              : null;
          return warning(q) ??
              (ams || left == null || need == null || need <= 0
                  ? tr.msgRemainingWeightNotVerified
                  : tr.msgExternalG((left.floor()).toString()));
        }

        final total = copies * (auto ? 1 : selected.length);
        return SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    Text(
                      widget.file['filename'] ?? sourceName(widget.file),
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    Text(
                      '${meta["embedded_printer"] ?? widget.file["sliced_for_model"] ?? tr.msgUnknownProfile}',
                      style: const TextStyle(color: mint),
                    ),
                    if (conflict || unknown)
                      Text(
                        conflict ? tr.profileConflict : tr.checkUnknownProfile,
                        style: const TextStyle(color: amber),
                      ),
                    if (failure != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            failure!,
                            style: const TextStyle(color: amber),
                          ),
                        ),
                      ),
                    if (plates.length > 1)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final e in plates)
                            ChoiceChip(
                              label: Text(tr.msgPlate((e["index"]).toString())),
                              selected: e == plate,
                              onSelected: (_) =>
                                  setState(() => index = e['index']),
                            ),
                        ],
                      ),
                    if (plate != null) Text(detailsLine(plate)),
                    if (!ok)
                      Text(
                        tr.msgNoConfirmedSliceSliceTheModelFirst,
                        style: TextStyle(color: amber),
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(child: Text(tr.msgCopiesPerQueue)),
                          tool(
                            tr.msgFewer,
                            Icons.remove,
                            copies > 1 ? () => setState(() => copies--) : null,
                          ),
                          Text('$copies'),
                          tool(
                            tr.msgMore,
                            Icons.add,
                            copies < 999
                                ? () => setState(() => copies++)
                                : null,
                          ),
                        ],
                      ),
                      if (need != null && need > 0)
                        Text(
                          tr.msgGPerQueueExcludesEarlierJobs(
                            (need.ceil()).toString(),
                          ),
                          style: const TextStyle(color: dim),
                        ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.msgManualStart),
                        subtitle: Text(
                          manual
                              ? tr.msgWaitForApproval
                              : tr.msgPrintingMayStartImmediately,
                          style: TextStyle(color: manual ? dim : amber),
                        ),
                        value: manual,
                        onChanged: (v) => setState(() => manual = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.msgAutoQueue93),
                        value: auto,
                        onChanged: (v) => setState(() {
                          auto = v;
                          chosen.clear();
                          manual = true;
                        }),
                      ),
                      if (auto) ...[
                        Text(
                          tr.msgBamDudeSelectsTheModelAndFeedSpool,
                          style: const TextStyle(color: amber),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tr.autoFeed),
                          subtitle: autoAms ? null : Text(tr.externalOnly),
                          value: autoAms,
                          onChanged: (v) => setState(() => autoAms = v),
                        ),
                      ] else ...[
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tr.msgUseAMS),
                          value: ams,
                          onChanged: (v) => setState(() => ams = v),
                        ),
                        for (final q in queues)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: chosen.contains(q['id']),
                            onChanged: !matchesModel(profile, q)
                                ? null
                                : (v) => setState(() {
                                    if (v == true) {
                                      chosen.add(q['id']);
                                    } else {
                                      chosen.remove(q['id']);
                                    }
                                  }),
                            title: Text(
                              q['swap_mode_enabled'] == true
                                  ? '${q["printer_name"]} · Swap Mode'
                                  : q['printer_name'],
                            ),
                            subtitle: Text(
                              '${q["printer_model"] ?? ""} · ${matchesModel(profile, q) ? supply(q) : tr.msgDifferentProfile}',
                              style: TextStyle(
                                color: warning(q) != null ? amber : dim,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
              if (ok)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: Text(tr.msgQueuePcs((total).toString())),
                    onPressed: total < 1 || conflict
                        ? null
                        : () async {
                            final text = [
                              sourceName(widget.file),
                              tr.msgPlate173(
                                (plate["index"]).toString(),
                                (copies).toString(),
                                (auto ? 1 : selected.length).toString(),
                                (total).toString(),
                              ),
                              if (auto)
                                tr.msgAutoQueue93
                              else
                                ...selected.map(
                                  (q) => '${q["printer_name"]} · ${supply(q)}',
                                ),
                              if (unknown) tr.checkUnknownProfile,
                              if (selected.any(
                                (q) => q['swap_mode_enabled'] == true,
                              ))
                                tr.swapNotice,
                              if (auto)
                                autoAms ? tr.autoFeed : tr.externalOnly
                              else
                                ams ? 'AMS' : tr.msgExternalSpool,
                              manual
                                  ? tr.msgManualStart
                                  : tr.msgPrintingMayStartImmediately175,
                              tr.msgCheckTheProfileNozzleMaterialAndEmpty,
                            ].join('\n');
                            final sent = await perform(
                              context,
                              tr.msgAddCopies((total).toString()),
                              text,
                              (active) async {
                                await widget.api.enqueue(
                                  profile,
                                  widget.lib,
                                  plate['index'],
                                  selected,
                                  copies,
                                  manual,
                                  auto ? autoAms : ams,
                                  active,
                                );
                                return tr.msgAddedToQueuePcs(
                                  (total).toString(),
                                );
                              },
                              onFailure: (e) {
                                if (!mounted) return;
                                setState(() {
                                  failure = explain(e);
                                  if (e is DispatchFailure) {
                                    chosen.removeAll(e.deselect);
                                  }
                                });
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted && scroll.hasClients) {
                                    scroll.jumpTo(0);
                                  }
                                });
                              },
                              danger: !manual,
                            );
                            if (sent && context.mounted) Navigator.pop(context);
                          },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
