/// Stremio settings: the account, the addon editor, the top-bar categories, the
/// catalog manager and the playback switches, in one place.
///
/// It is both a body of the Settings app (Services -> Stremio, `standalone:
/// false`: a plain column that lives in the settings page's own scroller) and a
/// full page the Stremio tab pushes (`standalone: true`: its own scaffold).
///
/// Only reachable on a build with the Stremio opt-in and where the platform
/// allows it ([isStremioSourcesAvailable]): the gate is checked before the hub
/// is touched, so a gated-off build never starts the core from here.
///
/// The addon editor is Stremio's own: the order is the order addons are asked
/// in (saved to the account when signed in), each addon can be switched off
/// locally, opened in its own configuration page, or uninstalled. Secrets stay
/// out of every message: the password and the manifest URL are cleared the
/// moment they are handed to the hub, a failed attempt has no "Retry" (there is
/// nothing to retry with), and an addon's configuration address is only ever
/// opened, never shown.
library;

import 'dart:async';

import 'package:fushi/src/media/video/stremio/stremio_dev_page.dart'
    show openStremioCore;
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart'
    show StremioPill, stremioTypeLabel;
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart'
    show safeStremioProviderName;
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_design_tokens.dart';
import 'package:fushi/src/utils/components/fushi_floating_chrome.dart';
import 'package:fushi/src/utils/components/fushi_icon_button.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/fushi_section_title.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/settings_shared.dart'
    show AdaptiveSettingsSwitchRow;
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Catalog types that always get a top-bar category row, whether or not an
/// addon has a catalog of that type right now.
const List<String> _kPresetTypes = <String>['channel', 'tv', 'other'];

/// One row of the "Top bar categories" list.
class _CategoryRow {
  const _CategoryRow(this.id, this.label);

  final String id;
  final String label;
}

class StremioSettingsPage extends StatefulWidget {
  const StremioSettingsPage({
    super.key,
    required this.appModel,
    this.standalone = false,
  });

  final AppModel appModel;

  /// A full page with its own scaffold (pushed from the Stremio tab) instead of
  /// a body inside the Settings app.
  final bool standalone;

  @override
  State<StremioSettingsPage> createState() => _StremioSettingsPageState();
}

class _StremioSettingsPageState extends State<StremioSettingsPage> {
  final StremioSessionHub _hub = StremioSessionHub.instance;

  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _manifest = TextEditingController();

  /// An action started on this page is running.
  bool _busy = false;
  String? _error;
  String? _info;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    if (!isStremioSourcesAvailable) return;
    _hub.addListener(_onHubChanged);
    _listening = true;
    unawaited(_start());
  }

  @override
  void dispose() {
    if (_listening) _hub.removeListener(_onHubChanged);
    _email.dispose();
    _password.dispose();
    _manifest.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    await _hub.ensureInitialized(widget.appModel, openStremioCore);
    if (mounted) setState(() {});
  }

  void _onHubChanged() {
    if (mounted) setState(() {});
  }

  /// Runs [action], keeping a value-free error. There is deliberately no retry
  /// closure: [action] may hold a password or a manifest URL.
  Future<void> _perform(Future<void> Function() action) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = describeStremioError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── actions ──────────────────────────────────────────────────────────────

  Future<void> _signIn() async {
    final String email = _email.text.trim();
    final String password = _password.text;
    if (email.isEmpty || password.isEmpty) return;
    final Future<void> attempt = _perform(() => _hub.login(email, password));
    // Emptied as soon as the attempt is under way; the local copy only lives
    // until the hub has handed it to the core.
    _password.clear();
    await attempt;
  }

  Future<void> _install() async {
    final Uri? uri = Uri.tryParse(_manifest.text.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'stremio') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      setState(() => _error = StremioText.addonHttpsOnly);
      return;
    }
    final String manifestUrl = uri.toString();
    final Future<void> attempt = _perform(() => _hub.install(manifestUrl));
    // The URL may carry an addon access token: gone from the field at once.
    _manifest.clear();
    await attempt;
  }

  Future<void> _move(int index, int delta) async {
    final StremioClient? client = _hub.client;
    if (client == null) return;
    final List<int>? order = stremioMovedAddonOrder(
      client.addons.length,
      index,
      delta,
    );
    if (order == null) return;
    await _perform(() => _hub.reorderAddons(order));
  }

  /// Opens the addon's own configuration page in the browser. The address is
  /// never shown or logged; only plain http(s) is launched.
  Future<void> _configure(StremioAddon addon) async {
    final String? raw = addon.configureUrl;
    final Uri? uri = raw == null ? null : Uri.tryParse(raw);
    bool opened = false;
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } on Object {
        opened = false;
      }
    }
    if (!opened && mounted) {
      setState(() => _error = StremioText.addonConfigureFailed);
    }
  }

  Future<void> _clearRemembered() async {
    await _hub.sourceMemory?.clear();
    if (mounted) setState(() => _info = StremioText.rememberedSourcesCleared);
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!widget.standalone) return _body(context);
    return FushiPageScaffold(
      title: StremioText.settingsTitle,
      body: Builder(
        builder: (BuildContext context) => FushiFloatingChromeInset(
          top: MediaQuery.paddingOf(context).top,
          child: ListView(
            padding: EdgeInsets.only(
              top: FushiFloatingChromeInset.of(context) + 8,
              bottom: MediaQuery.paddingOf(context).bottom + 32,
            ),
            children: <Widget>[_body(context)],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final double inset = FushiDesignTokens.of(context).spacing.rowHorizontal;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Column(
        key: const ValueKey<String>('stremio-settings'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: _children(context),
      ),
    );
  }

  List<Widget> _children(BuildContext context) {
    if (!isStremioSourcesAvailable) {
      return const <Widget>[Text(StremioText.settingsNotAvailable)];
    }
    final StremioClient? client = _hub.client;
    final StremioPrefsStore? prefs = _hub.prefs;
    if (!_hub.initialized || client == null || prefs == null) {
      return <Widget>[_starting(context)];
    }
    return <Widget>[
      if (_error != null) _notice(_error!, error: true),
      if (_info != null) _notice(_info!),
      ..._accountSection(context, client, prefs),
      ..._addonsSection(context, client),
      ..._categoriesSection(client, prefs),
      ..._catalogsSection(client, prefs),
      ..._playbackSection(prefs),
      const SizedBox(height: 24),
    ];
  }

  Widget _notice(String message, {bool error = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FushiInlineNotice(
      severity: error ? FushiNoticeSeverity.error : FushiNoticeSeverity.info,
      message: message,
      actions: <Widget>[
        FushiTextButton(
          onPressed: () => setState(() {
            _error = null;
            _info = null;
          }),
          child: const Text(StremioText.dismiss),
        ),
      ],
    ),
  );

  /// The core is starting, or failed to.
  Widget _starting(BuildContext context) {
    final String? failure = _hub.initError;
    if (failure != null) {
      return FushiInlineNotice(
        severity: FushiNoticeSeverity.error,
        message: failure,
        actions: <Widget>[
          FushiTextButton(
            onPressed: () => unawaited(_start()),
            child: const Text(StremioText.retry),
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Row(
        children: <Widget>[
          SizedBox.square(
            dimension: 20,
            child: adaptiveIndicator(context: context, strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          const Expanded(child: Text(StremioText.settingsStarting)),
        ],
      ),
    );
  }

  Widget _card(List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FushiCard(
      padding: EdgeInsets.zero,
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    ),
  );

  // ── account & auto-sync ──────────────────────────────────────────────────

  List<Widget> _accountSection(
    BuildContext context,
    StremioClient client,
    StremioPrefsStore prefs,
  ) {
    final bool working = _busy || _hub.busy || _hub.coreLoading;
    final bool signedIn = client.authenticated;
    return <Widget>[
      const FushiSectionTitle(StremioText.settingsAccountSection),
      FushiCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    signedIn
                        ? StremioText.statusSignedIn
                        : StremioText.statusGuest,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (client.pendingSync)
                  const StremioPill(label: StremioText.statusPendingSync),
                if (working)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: SizedBox.square(
                      dimension: 20,
                      child: adaptiveIndicator(
                        context: context,
                        strokeWidth: 2,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FushiOutlinedButton.icon(
                  onPressed: _busy || _hub.busy
                      ? null
                      : () => unawaited(_perform(_hub.sync)),
                  icon: const FushiIcon(FushiIcons.sync),
                  label: const Text(StremioText.sync),
                ),
                if (signedIn)
                  FushiOutlinedButton.icon(
                    onPressed: _busy || _hub.busy
                        ? null
                        : () => unawaited(_perform(_hub.logout)),
                    icon: const FushiIcon(FushiIcons.logout),
                    label: const Text(StremioText.signOut),
                  ),
              ],
            ),
            if (!signedIn) ...<Widget>[
              const SizedBox(height: 16),
              FushiTextField(
                controller: _email,
                labelText: StremioText.email,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
              ),
              const SizedBox(height: 8),
              FushiTextField(
                controller: _password,
                labelText: StremioText.password,
                obscureText: true,
                autocorrect: false,
                onSubmitted: (_) => unawaited(_signIn()),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FushiFilledButton.icon(
                  onPressed: _busy || _hub.busy
                      ? null
                      : () => unawaited(_signIn()),
                  icon: const FushiIcon(FushiIcons.login),
                  label: const Text(StremioText.signIn),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      _card(<Widget>[
        AdaptiveSettingsSwitchRow(
          title: StremioText.autoSync,
          subtitle: StremioText.autoSyncHint,
          value: prefs.autoSync,
          onChanged: (bool value) => unawaited(prefs.setAutoSync(value)),
        ),
      ]),
    ];
  }

  // ── addons ───────────────────────────────────────────────────────────────

  List<Widget> _addonsSection(BuildContext context, StremioClient client) {
    final List<StremioAddon> addons = client.addons;
    final bool locked = _busy || _hub.busy;
    return <Widget>[
      const FushiSectionTitle(StremioText.addonsSection),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          StremioText.addonsOrderHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (addons.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(StremioText.addonsEmpty),
        ),
      for (int i = 0; i < addons.length; i++)
        _addonCard(context, addons[i], i, addons.length, locked),
      const FushiSectionTitle(StremioText.addonInstallSection),
      FushiTextField(
        controller: _manifest,
        hintText: StremioText.addonUrlHintBoth,
        keyboardType: TextInputType.url,
        autocorrect: false,
        onSubmitted: (_) => unawaited(_install()),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: FushiFilledButton.tonal(
          // Installing always takes this explicit tap: nothing pastes or
          // auto-submits a manifest URL.
          onPressed: locked ? null : () => unawaited(_install()),
          child: const Text(StremioText.addonInstall),
        ),
      ),
      const SizedBox(height: 24),
    ];
  }

  Widget _addonCard(
    BuildContext context,
    StremioAddon addon,
    int index,
    int count,
    bool locked,
  ) {
    final ThemeData theme = Theme.of(context);
    final String resources = addon.resources.isEmpty
        ? StremioText.addonNoResources
        : addon.resources.join(' · ');
    final String? version = addon.version?.trim();
    final bool canConfigure = addon.configurable && addon.configureUrl != null;
    final bool disabled =
        _hub.prefs?.disabledAddons.contains(addon.key) ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FushiCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        safeStremioProviderName(addon.name),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (version != null && version.isNotEmpty)
                        StremioPill(label: StremioText.addonVersion(version)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  label: StremioText.addonEnabled,
                  child: adaptiveSwitch(
                    context: context,
                    value: !disabled,
                    onChanged: locked
                        ? null
                        : (bool enabled) => unawaited(
                            _perform(
                              () => _hub.setAddonEnabled(addon, enabled),
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              <String>[
                resources,
                if (addon.protected) StremioText.addonProtected,
                if (disabled) StremioText.addonDisabledTag,
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            if (!addon.usable)
              Text(
                StremioText.addonNotUsable,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FushiIconButton(
                  icon: FushiIcons.arrowUp,
                  tooltip: StremioText.addonMoveUp,
                  enabled: !locked && index > 0,
                  onTap: () => _move(index, -1),
                ),
                FushiIconButton(
                  icon: FushiIcons.arrowDown,
                  tooltip: StremioText.addonMoveDown,
                  enabled: !locked && index < count - 1,
                  onTap: () => _move(index, 1),
                ),
                if (canConfigure)
                  FushiTextButton(
                    onPressed: () => unawaited(_configure(addon)),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FushiIcon(FushiIcons.openInNew, size: 18),
                        SizedBox(width: 4),
                        Text(StremioText.addonConfigure),
                      ],
                    ),
                  ),
                if (!addon.protected)
                  FushiTextButton(
                    onPressed: locked
                        ? null
                        : () =>
                              unawaited(_perform(() => _hub.uninstall(addon))),
                    child: const Text(StremioText.addonUninstall),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── top-bar categories ───────────────────────────────────────────────────

  /// Movies, Series, Anime, every other catalog type that exists (plus the
  /// usual Channels / TV / Other), then Library. Home is handled apart: it is
  /// always shown.
  List<_CategoryRow> _categories(StremioClient client) {
    const Set<String> named = <String>{'movie', 'series', 'anime'};
    final List<String> otherTypes = <String>[
      ..._kPresetTypes,
      for (final StremioCatalog c in client.catalogs)
        if (c.browsable) c.type,
    ];
    final Set<String> seen = <String>{};
    return <_CategoryRow>[
      const _CategoryRow(kStremioMoviesSectionId, StremioText.sectionMovies),
      const _CategoryRow(kStremioSeriesSectionId, StremioText.sectionSeries),
      const _CategoryRow(kStremioAnimeSectionId, StremioText.sectionAnime),
      for (final String type in otherTypes)
        if (type.isNotEmpty &&
            !named.contains(type.toLowerCase()) &&
            seen.add(type))
          _CategoryRow(
            stremioTypeSectionId(type),
            StremioText.sectionForType(type),
          ),
      const _CategoryRow(kStremioLibrarySectionId, StremioText.sectionLibrary),
    ];
  }

  List<Widget> _categoriesSection(
    StremioClient client,
    StremioPrefsStore prefs,
  ) {
    return <Widget>[
      const FushiSectionTitle(StremioText.categoriesSection),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          StremioText.categoriesHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      _card(<Widget>[
        // Home is the way back: locked on.
        const AdaptiveSettingsSwitchRow(
          title: StremioText.sectionHome,
          subtitle: StremioText.categoryAlwaysShown,
          value: true,
          onChanged: null,
        ),
        for (final _CategoryRow row in _categories(client))
          AdaptiveSettingsSwitchRow(
            title: row.label,
            value: !prefs.hiddenSections.contains(row.id),
            onChanged: (bool shown) =>
                unawaited(prefs.setSectionHidden(row.id, !shown)),
          ),
      ]),
      const SizedBox(height: 12),
    ];
  }

  // ── catalogs ─────────────────────────────────────────────────────────────

  List<Widget> _catalogsSection(StremioClient client, StremioPrefsStore prefs) {
    final List<StremioCatalog> catalogs = <StremioCatalog>[
      for (final StremioCatalog c in client.catalogs)
        if (c.browsable) c,
    ];
    final int hidden = prefs.hiddenCatalogs.length;
    return <Widget>[
      const FushiSectionTitle(StremioText.catalogsSection),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          StremioText.catalogsManagerHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (catalogs.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(StremioText.catalogsNone),
        )
      else
        _card(<Widget>[
          for (final StremioCatalog c in catalogs)
            AdaptiveSettingsSwitchRow(
              title: safeStremioProviderName(c.name),
              subtitle:
                  '${stremioTypeLabel(c.type)} · '
                  '${safeStremioProviderName(c.provider)}',
              value: !prefs.hiddenCatalogs.contains(c.catalogKey),
              onChanged: (bool visible) =>
                  unawaited(prefs.setCatalogHidden(c.catalogKey, !visible)),
            ),
        ]),
      if (hidden > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: <Widget>[
              Expanded(child: Text(StremioText.catalogsHiddenCount(hidden))),
              FushiOutlinedButton(
                onPressed: () => unawaited(prefs.showAllCatalogs()),
                child: const Text(StremioText.showAllCatalogs),
              ),
            ],
          ),
        ),
      const SizedBox(height: 12),
    ];
  }

  // ── playback ─────────────────────────────────────────────────────────────

  List<Widget> _playbackSection(StremioPrefsStore prefs) {
    return <Widget>[
      const FushiSectionTitle(StremioText.playbackSection),
      _card(<Widget>[
        AdaptiveSettingsSwitchRow(
          title: StremioText.autoPickLast,
          subtitle: StremioText.autoPickLastHint,
          value: prefs.autoPickLastProvider,
          onChanged: (bool value) =>
              unawaited(prefs.setAutoPickLastProvider(value)),
        ),
      ]),
      Align(
        alignment: Alignment.centerLeft,
        child: FushiOutlinedButton(
          onPressed: () => unawaited(_clearRemembered()),
          child: const Text(StremioText.clearRememberedSources),
        ),
      ),
    ];
  }
}
