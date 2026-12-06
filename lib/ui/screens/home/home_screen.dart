import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';

import 'package:flutter/foundation.dart'
    show kIsWeb, listEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin/util/language_matching.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart' hide ImageType;
import 'package:window_manager/window_manager.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/models/home_row.dart';
import '../../../data/repositories/mdblist_repository.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../widgets/seerr/seerr_shortcuts.dart';
import '../../../data/services/background_service.dart';
import '../../widgets/rating_display.dart';
import '../../../data/services/theme_music_service.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/user_data_sync.dart';
import '../../../data/services/connectivity_service.dart';
import '../../../data/utils/media_type_badges.dart';
import '../../../l10n/app_localizations.dart';
import '../../../playback/appletv_preview_player.dart';
import '../../../playback/inline_preview_engine.dart';
import '../../../playback/media3_player_backend.dart';
import '../../../preference/home_section_config.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../widgets/exit_confirmation_dialog.dart';
import '../../widgets/overlay_sheet.dart';
import '../../widgets/quick_return_wrapper.dart';
import '../../../util/app_exit.dart';
import '../../../util/episode_playability.dart';
import '../../../util/overview_text.dart';
import '../../../util/global_shortcut_focus.dart';
import '../../widgets/focus/context_menu_sheet.dart';
import '../../widgets/focus/locked_focus_row.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/artwork_request_size.dart';
import '../../../util/platform_detection.dart';
import '../../../util/server_url.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../../navigation/playback_launcher.dart';
import '../detail/item_detail_screen.dart'
    show
        shouldForceTranscodeForDolbyVisionQueue,
        runWithDolbyVisionStartupFallbackPrompt;
import '../../../data/models/media_bar_state.dart';
import '../../../data/viewmodels/media_bar_view_model.dart';
import '../../widgets/grid_button_card.dart';
import '../../widgets/info_area.dart';
import '../../widgets/left_sidebar.dart';
import '../../widgets/library_row.dart';
import '../../widgets/media_bar.dart';
import '../../widgets/mediabar/banner_media_bar.dart';
import '../../widgets/image_source.dart';
import '../../widgets/media_badge.dart';
import '../../widgets/media_card.dart';
import '../../widgets/selector_builder.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/seasonal_effects.dart';
import '../../widgets/settings/settings_panel.dart';
import '../../widgets/debug/nav_debug_overlay.dart';
import '../../../util/debug/nav_debug_log.dart';
import '../../widgets/top_toolbar.dart';
import '../../navigation/home_refresh_bus.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';
import '../../navigation/route_lifecycle_observer.dart';
import '../../util/home_row_title_localizer.dart';
import '../../../util/game_library.dart';
import 'home_row_prefetch.dart';
import 'home_row_shift.dart';
import 'home_view_model.dart';
import '../../widgets/seerr/seerr_genre_label.dart';
import '../../widgets/skeleton/skeleton_home_row.dart';
import '../../widgets/skeleton/skeleton_shimmer.dart';

Color get _homeBackground => AppColorScheme.background;

/// How far the rows have to scroll before the return is worth offering.
const _kHomeStartThreshold = 20.0;

/// 30.09, Sid: "supprimer la coccinelle sur écran d'accueil (juste
/// débrancher on sait jamais)" - unplugged, not removed. Diagnosis moved to
/// the series detail page (see NavDebugOverlay in modern_detail_content.dart);
/// flip back to true if home needs it again.
/// 30.09 (later): home needed it again - "descends -> première ligne de mes
/// médias -> redescends -> ça saute direct à séries ajoutées récemment" with
/// a visible jolt, Classic and Modern both. Re-plugged.
const _showHomeNavDebugOverlay = true;

/// Room for the title, subtitle and gaps that sit under classic card artwork.
const _classicCardMetadataHeight = 50.0;

/// How far a focused card grows past the top of its row. The scale is anchored
/// at the bottom of the artwork, so all of the growth goes upward.
double _focusHeadroom(double imageHeight, bool cardExpansion) =>
    cardExpansion && !PlatformDetection.useMobileUi
    ? imageHeight * (MediaCard.focusScale - 1)
    : 0.0;

/// Clips inactive Classic rows where they pass behind the pinned info area.
///
/// The focused row must remain complete: it is the user's active navigation
/// target, and clipping its artwork can leave only the card metadata visible.
@visibleForTesting
double classicHomeRowOverlayClipTop({
  required bool isFocused,
  required double rowViewportTop,
  required double rowExtent,
  required double overlayBottom,
}) {
  if (isFocused) return 0.0;
  return (overlayBottom - rowViewportTop).clamp(0.0, rowExtent);
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @visibleForTesting
  static bool isRowModern(HomeRow row, UserPreferences prefs) =>
      _ContentRowsState._isRowModern(row, prefs);

  @visibleForTesting
  static bool isModernMyMediaStatic(HomeRow row, UserPreferences prefs) =>
      _ContentRowsState._isModernMyMediaStatic(row, prefs);

  @override
  Widget build(BuildContext context) {
    return const ResponsiveLayout(
      mobileBody: _HomeShell(),
      tvBody: _HomeShell(),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell>
    with WidgetsBindingObserver, RouteAware {
  final _backgroundService = GetIt.instance<BackgroundService>();
  final _userPrefs = GetIt.instance<UserPreferences>();
  final _themeMusicService = GetIt.instance<ThemeMusicService>();
  final _pluginSyncService = GetIt.instance<PluginSyncService>();
  final _connectivity = GetIt.instance.isRegistered<ConnectivityService>()
      ? GetIt.instance<ConnectivityService>()
      : null;
  bool _lastCanReachServer = true;
  late final HomeViewModel _viewModel;

  final ValueNotifier<AggregatedItem?> _selectedItemNotifier = ValueNotifier(null);
  final GlobalKey<_ContentRowsState> _contentRowsKey =
      GlobalKey<_ContentRowsState>();
  final ValueNotifier<String?> _backdropUrlNotifier = ValueNotifier(null);
  Timer? _selectionDebounce;
  Timer? _backdropDebounce;
  Timer? _hoverPauseTimer;
  StreamSubscription<String?>? _backgroundSub;
  final ValueNotifier<bool> _isHoverPausedNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _isScrolledToTopNotifier = ValueNotifier(true);
  String _lastSectionsJson = '';
  bool _lastMultiServer = false;
  bool _lastMergeContinueWatchingNextUp = false;
  String _lastHiddenCW = '{}';
  String _lastHiddenNU = '{}';
  String _lastBlockedParentalRatings = '';
  bool _lastSeerrAvailable = false;
  bool _themeMusicRegistered = false;
  String? _lastObservedPath;
  ModalRoute<dynamic>? _observedRoute;

  bool _lastEnableRadarrCalendar = false;
  bool _lastEnableSonarrCalendar = false;
  bool _lastMergeRadarrSonarrCalendars = false;
  bool _lastRadarrCalendarShowCinema = true;
  bool _lastRadarrCalendarShowDigital = true;
  bool _lastRadarrCalendarShowPhysical = true;
  bool _lastRadarrCalendarShowDate = true;
  bool _lastSonarrCalendarShowEpisodeInfo = true;
  bool _lastSonarrCalendarShowDate = true;

  static const _selectionDelay = Duration(milliseconds: 150);
  static const _backdropDelay = Duration(milliseconds: 200);

  @override
  void initState() {
    super.initState();
    _viewModel = GetIt.instance<HomeViewModel>();
    WidgetsBinding.instance.addObserver(this);
    appRouter.routerDelegate.addListener(_onRouteChanged);
    _lastObservedPath = appRouter.routerDelegate.currentConfiguration.uri.path;
    homeRefreshBus.addListener(_onHomeRefreshRequested);
    userDataSync.addListener(_onUserDataChanged);
    if (homeRefreshBus.consumePending()) {
      _viewModel.refresh(preserveExisting: true);
    }
    _backgroundSub = _backgroundService.backgroundStream.listen((url) {
      if (mounted) _backdropUrlNotifier.value = url;
    });
    _backdropUrlNotifier.value = _backgroundService.currentUrl;

    _lastSectionsJson = _userPrefs.get(UserPreferences.homeSectionsJson);
    _lastMultiServer = _userPrefs.get(
      UserPreferences.enableMultiServerLibraries,
    );
    _lastMergeContinueWatchingNextUp = _userPrefs.get(
      UserPreferences.mergeContinueWatchingNextUp,
    );
    _lastHiddenCW = _userPrefs.get(UserPreferences.hiddenContinueWatchingItems);
    _lastHiddenNU = _userPrefs.get(UserPreferences.hiddenNextUpSeries);
    _lastBlockedParentalRatings = _userPrefs.get(
      UserPreferences.blockedParentalRatings,
    );
    _lastSeerrAvailable = _pluginSyncService.seerrAvailable;
    _lastEnableRadarrCalendar = _userPrefs.get(UserPreferences.enableRadarrCalendar);
    _lastEnableSonarrCalendar = _userPrefs.get(UserPreferences.enableSonarrCalendar);
    _lastMergeRadarrSonarrCalendars = _userPrefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    _lastRadarrCalendarShowCinema = _userPrefs.get(UserPreferences.radarrCalendarShowCinema);
    _lastRadarrCalendarShowDigital = _userPrefs.get(UserPreferences.radarrCalendarShowDigital);
    _lastRadarrCalendarShowPhysical = _userPrefs.get(UserPreferences.radarrCalendarShowPhysical);
    _lastRadarrCalendarShowDate = _userPrefs.get(UserPreferences.radarrCalendarShowDate);
    _lastSonarrCalendarShowEpisodeInfo = _userPrefs.get(UserPreferences.sonarrCalendarShowEpisodeInfo);
    _lastSonarrCalendarShowDate = _userPrefs.get(UserPreferences.sonarrCalendarShowDate);

    _pluginSyncService.addListener(_onPluginSyncChanged);
    _userPrefs.addListener(_onPrefsChanged);
    _lastCanReachServer = _connectivity?.canReachServer ?? true;
    _connectivity?.addListener(_onServerReachabilityChanged);
    _maybeRegisterThemeMusic();
    _viewModel.load(preserveExisting: _viewModel.rows.isNotEmpty);
  }

  /// The rows on screen were built before the watched state changed, so patch
  /// them rather than refetch.
  void _onUserDataChanged() {
    if (!mounted) return;
    _viewModel.applyUserDataChanges();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || route == _observedRoute) return;
    if (_observedRoute != null) {
      routeLifecycleObserver.unsubscribe(this);
    }
    _observedRoute = route;
    routeLifecycleObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    if (_observedRoute != null) {
      routeLifecycleObserver.unsubscribe(this);
      _observedRoute = null;
    }
    appRouter.routerDelegate.removeListener(_onRouteChanged);
    homeRefreshBus.removeListener(_onHomeRefreshRequested);
    userDataSync.removeListener(_onUserDataChanged);
    WidgetsBinding.instance.removeObserver(this);
    _selectionDebounce?.cancel();
    _backdropDebounce?.cancel();
    _hoverPauseTimer?.cancel();
    _backgroundSub?.cancel();
    _selectedItemNotifier.dispose();
    _backdropUrlNotifier.dispose();
    _isHoverPausedNotifier.dispose();
    _isScrolledToTopNotifier.dispose();
    _pluginSyncService.removeListener(_onPluginSyncChanged);
    _userPrefs.removeListener(_onPrefsChanged);
    _connectivity?.removeListener(_onServerReachabilityChanged);
    if (_themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
    super.dispose();
  }


  void _onPluginSyncChanged() {
    if (!mounted) return;
    final seerrAvailable = _pluginSyncService.seerrAvailable;
    if (seerrAvailable == _lastSeerrAvailable) return;
    _lastSeerrAvailable = seerrAvailable;
    _viewModel.refresh(preserveExisting: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _viewModel.refresh(preserveExisting: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        (state == AppLifecycleState.inactive &&
            !PlatformDetection.isDesktop &&
            !PlatformDetection.isWeb)) {
      _themeMusicService.fadeOutAndStop();
    }
  }

  void _onHomeRefreshRequested() {
    if (!mounted) return;
    _viewModel.refresh(preserveExisting: true);
  }

  void _onServerReachabilityChanged() {
    final canReach = _connectivity?.canReachServer ?? true;
    final reloads = HomeViewModel.reloadsOnReachability(
      canReachServer: canReach,
      couldReachServer: _lastCanReachServer,
    );
    _lastCanReachServer = canReach;
    if (!reloads || !mounted) return;
    _viewModel.refresh(preserveExisting: true);
  }

  void _onPrefsChanged() {
    if (!mounted) return;
    final currentJson = _userPrefs.get(UserPreferences.homeSectionsJson);
    final currentMultiServer = _userPrefs.get(
      UserPreferences.enableMultiServerLibraries,
    );
    final currentMergeContinueWatchingNextUp = _userPrefs.get(
      UserPreferences.mergeContinueWatchingNextUp,
    );
    final currentBlocked = _userPrefs.get(
      UserPreferences.blockedParentalRatings,
    );
    final currentHiddenCW = _userPrefs.get(UserPreferences.hiddenContinueWatchingItems);
    final currentHiddenNU = _userPrefs.get(UserPreferences.hiddenNextUpSeries);
    final currentEnableRadarr = _userPrefs.get(UserPreferences.enableRadarrCalendar);
    final currentEnableSonarr = _userPrefs.get(UserPreferences.enableSonarrCalendar);
    final currentMerge = _userPrefs.get(UserPreferences.mergeRadarrSonarrCalendars);
    final currentShowCinema = _userPrefs.get(UserPreferences.radarrCalendarShowCinema);
    final currentShowDigital = _userPrefs.get(UserPreferences.radarrCalendarShowDigital);
    final currentShowPhysical = _userPrefs.get(UserPreferences.radarrCalendarShowPhysical);
    final currentShowDate = _userPrefs.get(UserPreferences.radarrCalendarShowDate);
    final currentShowEpisodeInfo = _userPrefs.get(UserPreferences.sonarrCalendarShowEpisodeInfo);
    final currentShowSonarrDate = _userPrefs.get(UserPreferences.sonarrCalendarShowDate);

    if (currentJson != _lastSectionsJson ||
        currentMultiServer != _lastMultiServer ||
        currentMergeContinueWatchingNextUp != _lastMergeContinueWatchingNextUp ||
        currentBlocked != _lastBlockedParentalRatings ||
        currentHiddenCW != _lastHiddenCW ||
        currentHiddenNU != _lastHiddenNU ||
        currentEnableRadarr != _lastEnableRadarrCalendar ||
        currentEnableSonarr != _lastEnableSonarrCalendar ||
        currentMerge != _lastMergeRadarrSonarrCalendars ||
        currentShowCinema != _lastRadarrCalendarShowCinema ||
        currentShowDigital != _lastRadarrCalendarShowDigital ||
        currentShowPhysical != _lastRadarrCalendarShowPhysical ||
        currentShowDate != _lastRadarrCalendarShowDate ||
        currentShowEpisodeInfo != _lastSonarrCalendarShowEpisodeInfo ||
        currentShowSonarrDate != _lastSonarrCalendarShowDate) {
      _lastSectionsJson = currentJson;
      _lastMultiServer = currentMultiServer;
      _lastMergeContinueWatchingNextUp = currentMergeContinueWatchingNextUp;
      _lastBlockedParentalRatings = currentBlocked;
      _lastHiddenCW = currentHiddenCW;
      _lastHiddenNU = currentHiddenNU;
      _lastEnableRadarrCalendar = currentEnableRadarr;
      _lastEnableSonarrCalendar = currentEnableSonarr;
      _lastMergeRadarrSonarrCalendars = currentMerge;
      _lastRadarrCalendarShowCinema = currentShowCinema;
      _lastRadarrCalendarShowDigital = currentShowDigital;
      _lastRadarrCalendarShowPhysical = currentShowPhysical;
      _lastRadarrCalendarShowDate = currentShowDate;
      _lastSonarrCalendarShowEpisodeInfo = currentShowEpisodeInfo;
      _lastSonarrCalendarShowDate = currentShowSonarrDate;

      _viewModel.refresh();
    }
    _maybeRegisterThemeMusic();
    setState(() {});
  }

  void onItemSelected(
      AggregatedItem? item, {
        bool preserveBackground = false,
      }) {
    _selectionDebounce?.cancel();
    _selectionDebounce = Timer(_selectionDelay, () {
      if (!mounted) return;
      _selectedItemNotifier.value = item;
      _isHoverPausedNotifier.value = true;

      _hoverPauseTimer?.cancel();
      _hoverPauseTimer = Timer(const Duration(seconds: 15), () {
        if (mounted) _isHoverPausedNotifier.value = false;
      });

      _backdropDebounce?.cancel();

      if (!preserveBackground) {
        _backdropDebounce = Timer(_backdropDelay, () {
          _backgroundService.setBackground(
            item,
            context: BlurContext.browsing,
          );
        });
      }

      _maybePlayThemeMusic(item);
    });
  }

  void _maybeRegisterThemeMusic() {
    final shouldRegister =
        !PlatformDetection.isMobile &&
        _userPrefs.get(UserPreferences.themeMusicEnabled) &&
        _userPrefs.get(UserPreferences.themeMusicOnHomeRows);
    if (shouldRegister && !_themeMusicRegistered) {
      _themeMusicService.registerDetailScreen(this);
      _themeMusicRegistered = true;
    } else if (!shouldRegister && _themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
  }

  void _maybePlayThemeMusic(AggregatedItem? item) {
    _maybeRegisterThemeMusic();
    if (!_isHomeRouteActive()) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    if (!_themeMusicRegistered) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    if (item == null) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    _themeMusicService.playForItem(item);
  }

  bool _isHomeRouteActive() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    return path == Destinations.home ||
        path.startsWith('${Destinations.home}/');
  }

  void _onRouteChanged() {
    if (!mounted) return;
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    if (path == _lastObservedPath) return;
    _lastObservedPath = path;

    final onHome = _isHomeRouteActive();
    if (!onHome) {
      if (_themeMusicRegistered) {
        _themeMusicService.unregisterDetailScreen(this);
        _themeMusicRegistered = false;
      }
      _themeMusicService.fadeOutAndStop();
      return;
    }

    _maybeRegisterThemeMusic();
    if (_selectedItemNotifier.value != null) {
      _maybePlayThemeMusic(_selectedItemNotifier.value);
      _restoreBackdropForSelection();
    }
  }

  // 28.10, Sid ("si je rentre dans la fiche série et que je reviens en
  // arrière, le fond d'écran reste noir... je dois aller sur une autre pour
  // que ça revienne") - the detail screen clears the shared
  // BackgroundService on its own dispose (item_detail_screen.dart), and the
  // only thing that ever re-populates it is onItemSelected(), which only
  // fires on an actual focus/selection CHANGE. Returning to the same still-
  // selected item never re-triggers it, so it stayed whatever the detail
  // screen left it as - cleared. Theme music already re-asserts itself on
  // return for the exact same reason; the backdrop needs the same
  // treatment, from both return paths (go_router's _onRouteChanged and the
  // RouteAware didPopNext below - which one actually fires depends on how
  // the detail screen was opened).
  void _restoreBackdropForSelection() {
    _backgroundService.setBackground(
      _selectedItemNotifier.value,
      context: BlurContext.browsing,
    );
  }

  @override
  void didPushNext() {
    _contentRowsKey.currentState?.noteLeavingHome();
    if (_themeMusicRegistered) {
      _themeMusicService.unregisterDetailScreen(this);
      _themeMusicRegistered = false;
    }
    _themeMusicService.fadeOutAndStop();
    _contentRowsKey.currentState?._finishSharedPreview(releaseResources: true);
  }

  @override
  void didPopNext() {
    if (!_isHomeRouteActive()) {
      _themeMusicService.fadeOutAndStop();
      return;
    }
    // Only the resume / next-up rows can change from viewing an item, so a
    // lightweight in-place refresh keeps every other row (its paginated items,
    // scroll offset, and focus) intact. A full refresh still runs on the Home
    // button and pull-to-refresh. The refresh can remove a row that refetched
    // empty, so once it lands, re-assert focus in case it held the focused row.
    Future.delayed(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      await _viewModel.refreshResumeAndNextUp();
      if (!mounted) return;
      _contentRowsKey.currentState?.ensureFocusAfterReturnRefresh();
    });
    _contentRowsKey.currentState?.reassertNavigationCallbacks();
    _contentRowsKey.currentState?.restoreReturnFocus();
    _maybeRegisterThemeMusic();
    if (_selectedItemNotifier.value != null) {
      _maybePlayThemeMusic(_selectedItemNotifier.value);
      _restoreBackdropForSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final backdropEnabled = _userPrefs.get(UserPreferences.backdropEnabled);
    final blurAmount = _userPrefs
        .get(UserPreferences.browsingBackgroundBlurAmount)
        .toDouble();
    final seasonalEffect = _userPrefs.get(UserPreferences.seasonalSurprise);
    final mediaBarMode = UserPreferences.normalizeMediaBarMode(
      _userPrefs.get(UserPreferences.mediaBarMode),
    );
    final useMakdBackdropFx =
        PlatformDetection.useMobileUi &&
        mediaBarMode == UserPreferences.mediaBarModeMakd;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // 27.10, Sid ("si je vais sur plus, ça affiche tout et qu'ensuite
        // je fais le swipe de retour, ça me propose de fermer Moonfin, ça
        // ne me renvoie pas à la page d'avant") - "Voir plus" n'est qu'un
        // setState local, pas une vraie route, donc le retour tombait tout
        // droit sur la confirmation de sortie de l'appli. Un retour
        // replie d'abord la grille "Voir plus" quand elle est dépliée.
        final contentRows = _contentRowsKey.currentState;
        if (contentRows != null && contentRows._showAllLibraryTiles) {
          contentRows._setShowAllLibraryTiles(false);
          return;
        }
        _showExitConfirmation(context);
      },
      child: Scaffold(
        backgroundColor: _homeBackground,
        body: NavigationLayout(
          activeRoute: Destinations.home,
          child: QuickReturnWrapper(
            isAtStart: _isScrolledToTopNotifier,
            onReturn: () => _contentRowsKey.currentState?.returnToTop(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (backdropEnabled)
                  ValueListenableBuilder<String?>(
                    valueListenable: _backdropUrlNotifier,
                    builder: (context, url, _) {
                      return _Backdrop(
                        url: url,
                        blurAmount: blurAmount,
                        useMakdBackdropFx: useMakdBackdropFx,
                      );
                    },
                  ),
                const _GradientScrim(),
                Positioned.fill(
                  child: _ContentRows(
                    key: _contentRowsKey,
                    viewModel: _viewModel,
                    mediaBarViewModel: _viewModel.mediaBarViewModel,
                    prefs: _userPrefs,
                    selectedItemNotifier: _selectedItemNotifier,
                    onItemSelected: onItemSelected,
                    isHoverPausedNotifier: _isHoverPausedNotifier,
                    isScrolledToTopNotifier: _isScrolledToTopNotifier,
                    onScrolledToTopChanged: (atTop) {
                      if (atTop != _isScrolledToTopNotifier.value) {
                        _isScrolledToTopNotifier.value = atTop;
                      }
                    },
                  ),
                ),
                if (seasonalEffect != 'none')
                  Positioned.fill(child: SeasonalEffects(effect: seasonalEffect)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showExitConfirmation(BuildContext context) async {
    if (!_userPrefs.get(UserPreferences.confirmExit)) {
      await AppExit.closeApp();
      return;
    }
    final navContext = appRouter.routerDelegate.navigatorKey.currentContext;
    await showExitConfirmationDialog(navContext ?? context);
  }
}

class _GradientScrim extends StatelessWidget {
  const _GradientScrim();

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppColorScheme.scrim.withValues(alpha: 0.8),
              AppColorScheme.scrim.withValues(alpha: 0.4),
              AppColorScheme.scrim.withValues(alpha: 0.8),
            ],
            stops: [0.0, 0.3, 1.0],
          ),
        ),
        child: SizedBox.expand(),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  final String? url;
  final double blurAmount;
  final bool useMakdBackdropFx;

  const _Backdrop({
    this.url,
    required this.blurAmount,
    this.useMakdBackdropFx = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FullscreenBackdropSwitcher(
        imageUrl: url,
        duration: BackgroundService.transitionDuration,
        imageBuilder: (imageUrl) {
          final image = _blurredImage(context, imageUrl, blurAmount);
          if (!useMakdBackdropFx) {
            return image;
          }

          return ClipRect(
            child: TweenAnimationBuilder<double>(
              key: ValueKey('makd_home_backdrop_$imageUrl'),
              tween: Tween(begin: 1.0, end: 1.08),
              duration: const Duration(seconds: 10),
              curve: Curves.easeOut,
              builder: (context, scale, child) {
                return Transform.scale(
                  scale: scale,
                  alignment: Alignment.center,
                  child: child,
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  image,
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColorScheme.scrim.withValues(alpha: 0.26),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _blurredImage(BuildContext context, String imageUrl, double blur) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final targetPxWidth =
        (blur > 0
                ? viewportWidth * pixelRatio * 0.6
                : viewportWidth * pixelRatio)
            .round();
    final maxWidth = targetPxWidth < 480
        ? 480
        : (targetPxWidth > 1280 ? 1280 : targetPxWidth);
    final image = BoundedNetworkImage(
      imageUrl: imageUrl,
      scale: blur > 0 ? 0.3 : 1.0,
      minWidth: 320,
      maxWidth: maxWidth,
      priority: ImageFetchPriority.high,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (blur <= 0) return image;
    final sigma = GlassSettings.decorativeSigma(blur);
    return ImageFiltered(
      imageFilter: ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.decal,
      ),
      child: image,
    );
  }
}

class _ContentRows extends StatefulWidget {
  final HomeViewModel viewModel;
  final MediaBarViewModel mediaBarViewModel;
  final UserPreferences prefs;
  final ValueNotifier<AggregatedItem?> selectedItemNotifier;
  final void Function(
      AggregatedItem? item, {
      bool preserveBackground,
      }) onItemSelected;
  final ValueNotifier<bool> isHoverPausedNotifier;
  final ValueNotifier<bool> isScrolledToTopNotifier;
  final ValueChanged<bool>? onScrolledToTopChanged;

  const _ContentRows({
    super.key,
    required this.viewModel,
    required this.mediaBarViewModel,
    required this.prefs,
    required this.selectedItemNotifier,
    required this.onItemSelected,
    required this.isHoverPausedNotifier,
    required this.isScrolledToTopNotifier,
    this.onScrolledToTopChanged,
  });

  @override
  State<_ContentRows> createState() => _ContentRowsState();
}

class _ContentRowsState extends State<_ContentRows>
    with WidgetsBindingObserver, WindowListener
    implements AudioOwnable {
  /// A wide artwork row has no modern variant, so beside rows drawing at twice
  /// the poster height it reads as a band of undersized cards. This brings the
  /// two back to roughly the same height.
  static const double _wideArtworkModernScale = 2.5;

  static const double _kHomeRowLabelInset = 16.0;
  static const double _focusedRowExtraSpacing = 20.0;
  static const Duration _focusedRowSpacingDuration = Duration(
    milliseconds: 200,
  );
  final _scrollController = ScrollController();
  final _mediaBarFocusNode = FocusNode(debugLabel: 'home_media_bar_focus');
  final _playbackManager = GetIt.instance<PlaybackManager>();
  final _audioArbiter = GetIt.instance<PlaybackArbiter>();
  // The playback module only registers a Media3 backend on some platforms, so
  // ask the container instead of repeating its platform list here.
  final Media3PlayerBackend? _media3PreviewBackend =
      GetIt.instance.isRegistered<Media3PlayerBackend>()
      ? GetIt.instance<Media3PlayerBackend>()
      : null;
  final _themeMusicService = GetIt.instance<ThemeMusicService>();
  // Row keys, scroll controllers, and their last offsets are keyed by row.id
  // so a row keeps its own state even when a refresh reorders or shrinks the
  // list. Index-keyed state would bind to the wrong row and dispose the
  // trailing row's state, killing focus if it lived there.
  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, GlobalKey> _rowContainerKeys = {};
  // 29.09: the "Mes bibliothèques" grid (HomeRowType.libraryTiles) renders
  // as a plain Wrap of GridButtonCard, not a LockedFocusRow like every
  // other row - see _buildLibraryTilesGrid's own comment. That row never
  // had a _rowKeys entry, so _rowStateOf(rowIndex) always returned null for
  // it, and _requestRowFocusFromMemory's fallback (also _rowStateOf-based)
  // failed the same way - confirmed via NavDebugLog on Sid's real TV
  // tonight: "rowState=NULL (using memory fallback)" on every attempt to
  // D-pad down past Continue Watching into this row. These give it its own
  // focus target per tile so _focusLibraryGridRow below has something to
  // request focus on.
  final Map<String, List<FocusNode>> _libraryGridFocusNodes = {};
  // 29.10, Sid ("chevron sur TV, je sais pas comment l'atteindre avec la
  // télécommande") - the chevron lives in the row's header, outside the
  // Wrap grid's own D-pad traversal, so it was geometrically orphaned: UP
  // from the top grid row escaped straight to the row above instead.
  final Map<String, FocusNode> _libraryExpandToggleFocusNodes = {};
  final Map<String, ScrollController> _rowHorizontalControllers = {};
  final Map<String, double> _rowHorizontalOffsetsById = {};
  // 29.09, Sid: "j'en lance un et finalement je reviens en arrière, il
  // vient se mettre en tête de liste mais la liste ne bouge pas" - a
  // resumed item jumping to the front of Continue Watching/Next Up is
  // exactly the point of that row, but the row's own ScrollController
  // (cached per row.id, see _rowHorizontalController below) keeps
  // whatever pixel offset it had before, so the reordered front item
  // lands off-screen to the left instead of back at the start. Tracked
  // here so _resetScrollOnResumeReorder can tell a real reorder (the
  // first item's identity changed) apart from an ordinary refresh.
  final Map<String, String?> _rowFirstItemIds = {};
  List<HomeRow>? _cachedExtentRows;
  PosterSize? _cachedExtentPosterSize;
  double? _cachedExtentDesktopScale;
  bool? _cachedExtentFullScreenRows;
  HomeRowsStyle? _cachedExtentHomeRowsStyle;
  bool? _cachedExtentShowInfoOverlay;
  NavbarPosition? _cachedExtentNavbarPosition;
  double? _cachedExtentViewportHeight;
  int _cachedExtentPrefsVersion = -1;
  List<double>? _cachedRowExtents;
  int _layoutPrefsVersion = 0;
  Type? _lastMediaBarStateRuntime;
  int _lastMediaBarItemCount = 0;
  // Cache for non-focused row image URLs (independent of focus state). Cleared
  // with the extent cache on data/pref/scale change, and size-capped.
  final Map<String, String?> _rowImageUrlCache = {};
  final Map<String, String> _dynamicBackdrops = {};
  final Set<String> _fetchingBackdrops = {};
  // 01.10, Sid: "une pochette en fond flou? une réellement présente dans
  // la bibliothèque (pas comme emby qui montre des pochettes disparues
  // depuis bien longtemps)" - a Random, recursive, limit:1 query against
  // the library's own current contents each time, never a cached/stale
  // field off the library item itself, so a deleted item's artwork can
  // never show up here the way Emby's own library tile sometimes does.
  final Map<String, String> _libraryBackdropUrls = {};
  final Set<String> _fetchingLibraryBackdrops = {};
  // 26.10, Sid ("choisir lesquels je veux voir, les autres via un bouton
  // voir plus") - état purement local (pas une préférence) : repart à faux
  // à chaque ouverture de l'app/retour sur l'accueil, exprès - elle garde
  // le contrôle sur CE que montre la grille par défaut (via
  // UserPreferences.libraryTilesSelectedIds), pas sur si elle l'a laissée
  // dépliée la dernière fois.
  bool _showAllLibraryTiles = false;

  // 29.10, Sid ("je clique ça superpose avec les zones en dessous... je
  // reclique ça ferme mais ca cree des espaces entre les zones") - toggling
  // this changes how tall the library tiles row actually renders (more or
  // fewer lines), but _rowExtentsFor's cache key never included it, so the
  // outer virtualized list kept reserving the PREVIOUS height - too short
  // right after expanding (overlap with the row below), too tall right
  // after collapsing (dead gap). It only looked "fixed" a tap later because
  // something unrelated happened to bump _layoutPrefsVersion in between.
  // Routes every place that sets the flag through here so the cache always
  // invalidates with it.
  void _setShowAllLibraryTiles(bool value) {
    if (_showAllLibraryTiles == value) return;
    setState(() {
      _showAllLibraryTiles = value;
      _layoutPrefsVersion++;
    });
  }

  final Map<int, double> _staticRowHeightCache = {};
  final ValueNotifier<int?> _activeFocusedRowNotifier = ValueNotifier(null);
  // Id of the row that last held focus. Unlike _activeFocusedRowIndex (which is
  // nulled when focus leaves for a pushed route), this survives navigation so
  // focus can be restored to the same row+item on return.
  String? _lastFocusedRowId;
  bool _returnFocusToMediaBar = false;
  // Row the viewport was anchored to when a details route covered home. An id
  // rather than an index, since the return refresh can delete a row above it.
  // Separate from _lastFocusedRowId because desktop never writes that one, as
  // its active row comes from the scroll offset instead of row focus. Cleared
  // as soon as the user navigates or scrolls so the delayed realign on return
  // can never drag them back.
  String? _returnScrollRowId;
  int? get _activeFocusedRowIndex => _activeFocusedRowNotifier.value;
  set _activeFocusedRowIndex(int? value) {
    if (_activeFocusedRowNotifier.value != value) {
      _activeFocusedRowNotifier.value = value;
    }
  }
  Timer? _previewDelayTimer;
  Timer? _previewStopTimer;
  StreamSubscription<bool>? _mainPlaybackSub;
  Player? _previewPlayer;
  VideoController? _previewController;
  AppleTvPreviewPlayer? _appleTvPreviewPlayer;
  StreamSubscription<void>? _appleTvPreviewCompletedSub;
  MediaServerClient? _previewEncodingClient;
  String? _previewPlaySessionId;
  int _previewRequestId = 0;
  bool _mainPlaybackActive = false;
  bool _previewUsingMedia3 = false;
  bool _previewUsingAppleTv = false;
  final ValueNotifier<double> _scrollOffsetNotifier = ValueNotifier<double>(0);
  double _previewStartScrollOffset = 0;
  bool get _isScrolledToTop => widget.isScrolledToTopNotifier.value;
  final ValueNotifier<bool> _isActivelyScrollingNotifier = ValueNotifier(false);
  bool get _isActivelyScrolling => _isActivelyScrollingNotifier.value;
  set _isActivelyScrolling(bool value) {
    if (_isActivelyScrollingNotifier.value != value) {
      _isActivelyScrollingNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _infoRevealedNotifier = ValueNotifier(false);
  bool get _infoRevealed => _infoRevealedNotifier.value;
  set _infoRevealed(bool value) {
    if (_infoRevealedNotifier.value != value) {
      _infoRevealedNotifier.value = value;
      _updateOffsets();
      if (mounted) {
        setState(() {});
      }
    }
  }

  Timer? _scrollIdleTimer;
  double _lastActiveRowOffsetUpdate = 0;
  bool _initialFocusResolved = false;
  bool _hasEverFocusedHomeContent = false;
  String? _lastObservedPath;
  bool _suppressNextRowPreviewFromMediaBar = false;
  bool _forceRevealOnNextRowFocusFromMediaBar = false;
  DateTime? _lastScrollTime;
  DateTime? _lastMouseWheelTime;
  DateTime? _lastVerticalNavAt;
  bool _verticalNavInFlight = false;
  bool _windowHasFocus = true;
  bool _holdMediaBarWhileSidebarFocused = false;

  String? _pendingPreviewKey;

  final ValueNotifier<String?> _activePreviewKeyNotifier = ValueNotifier(null);
  String? get _activePreviewKey => _activePreviewKeyNotifier.value;
  set _activePreviewKey(String? value) {
    if (_activePreviewKeyNotifier.value != value) {
      _activePreviewKeyNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _previewReadyNotifier = ValueNotifier(false);
  bool get _previewReady => _previewReadyNotifier.value;
  set _previewReady(bool value) {
    if (_previewReadyNotifier.value != value) {
      _previewReadyNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _mediaBarVisibleNotifier = ValueNotifier(true);
  bool get _mediaBarVisible => _mediaBarVisibleNotifier.value;
  set _mediaBarVisible(bool value) {
    if (_mediaBarVisibleNotifier.value != value) {
      _mediaBarVisibleNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _chromeFocusActiveNotifier = ValueNotifier(false);
  bool get _chromeFocusActive => _chromeFocusActiveNotifier.value;
  set _chromeFocusActive(bool value) {
    if (_chromeFocusActiveNotifier.value != value) {
      _chromeFocusActiveNotifier.value = value;
    }
  }

  final ValueNotifier<bool> _chromeAudioActiveNotifier = ValueNotifier(false);
  set _chromeAudioActive(bool value) {
    if (_chromeAudioActiveNotifier.value != value) {
      _chromeAudioActiveNotifier.value = value;
    }
  }

  double get _scrollOffset => _scrollOffsetNotifier.value;
  set _scrollOffset(double value) {
    if (_scrollOffsetNotifier.value != value) {
      _scrollOffsetNotifier.value = value;
      _scheduleRowPrefetch();
    }
  }
  bool get _isSidebarFocus => LeftSidebar.isFocusedNotifier.value;
  bool _wasSidebarFocused = false;
  VoidCallback? _previousFocusContentFromNavbarCallback;
  FocusNode? _lastGlobalPrimaryFocus;
  // Which v2 card is expanded by touch, by mouse, and by a D-pad dwell. Kept
  // as notifiers rather than state, because a hover or a 70 ms dwell settle
  // used to rebuild the whole rows subtree when only two cards changed. Each
  // card watches these through a selector and rebuilds when its own answer
  // flips.
  final ValueNotifier<String?> _mobilePressedV2Key = ValueNotifier(null);
  final ValueNotifier<String?> _mouseHoveredV2Key = ValueNotifier(null);
  final ValueNotifier<String?> _settledV2PreviewKey = ValueNotifier(null);
  late final Listenable _v2ExpansionListenable = Listenable.merge([
    _mobilePressedV2Key,
    _mouseHoveredV2Key,
    _settledV2PreviewKey,
  ]);

  /// Whether the card for [previewKey] paints expanded.
  bool _effectiveV2Focused({
    required String previewKey,
    required bool isFocused,
    required bool isRowsV2,
    required bool isV2MobileTouch,
    required bool delayExpansion,
  }) {
    if (!isRowsV2) return isFocused;
    if (isV2MobileTouch) return _mobilePressedV2Key.value == previewKey;
    final isHoverFocused = _mouseHoveredV2Key.value == previewKey;
    final isDwellSettled =
        !delayExpansion || _settledV2PreviewKey.value == previewKey;
    return isHoverFocused || (isFocused && isDwellSettled);
  }
  Timer? _v2ExpansionDwellTimer;
  final Set<String> _v2FocusPrefetchedUrls = <String>{};

  // Warming the next rows' posters. Debounced like the backdrop, because a
  // held D-pad passes rows the user never settles on. Capped in flight so the
  // low lane stays fed without a queue of dozens behind the visible batch.
  Timer? _rowPrefetchDebounce;
  final Set<String> _rowPrefetchedUrls = <String>{};
  int _rowPrefetchInFlight = 0;
  bool _isBackgrounded = false;
  static const _rowPrefetchDelay = Duration(milliseconds: 250);
  static const _rowPrefetchMaxInFlight = 8;
  static const _rowPrefetchCardSpacing = 16.0;
  final ValueNotifier<Map<String, Map<String, double>>> _v2AdditionalRatingsNotifier = ValueNotifier({});
  Map<String, Map<String, double>> get _v2AdditionalRatingsByKey => _v2AdditionalRatingsNotifier.value;
  final Map<String, Future<void>> _v2RatingsRequests = {};
  late bool _lastMedia3PreviewPreference;
  List<double> _rowTopOffsets = [];
  List<double> _rowExtents = [];
  List<double> _cachedRowTargetOffsets = [];
  double _cachedRowTargetMaxScrollExtent = -1.0;
  bool _cachedRowTargetFullScreenRows = false;
  double _cachedRowTargetFocusTop = -1.0;
  double _overlayBottom = 0;
  static const _previewScrollThreshold = 150.0;
  static const _previewOpenTimeout = Duration(seconds: 10);
  static const _pinTransitionDistance = 96.0;
  static const _previewStartDelay = Duration(milliseconds: 1200);
  static const _focusHandoffDuration = Duration(milliseconds: 220);
  static const _focusHandoffCurve = Curves.easeInOutCubic;
  static const _mediaBarFadeDuration = Duration(milliseconds: 220);
  static const double _activeRowRecalcDistance = 48.0;

  void _markUserGesture() {
    if (!kIsWeb) return;
    if (!widget.prefs.get(UserPreferences.previewAudioEnabled)) return;
    final player = _previewPlayer;
    if (player == null || _activePreviewKey == null) return;
    unawaited(player.setVolume(100.0));
  }

  @override
  void didUpdateWidget(covariant _ContentRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    final rowsChanged = !listEquals(oldWidget.viewModel.rows, widget.viewModel.rows);
    if (rowsChanged || oldWidget.prefs != widget.prefs) {
      _invalidateStaticRowHeightCache();
    }
  }

  void _invalidateStaticRowHeightCache() {
    _staticRowHeightCache.clear();
  }

  void _invalidateRowTargetOffsetCache() {
    _cachedRowTargetOffsets = [];
    _cachedRowTargetMaxScrollExtent = -1.0;
    _cachedRowTargetFullScreenRows = false;
    _cachedRowTargetFocusTop = -1.0;
  }

  double _desktopRowFocusTargetTop() {
    if (!_scrollController.hasClients) return 0.0;
    final viewportHeight = _scrollController.position.viewportDimension;
    if (viewportHeight <= 0.0) return 0.0;
    if (_showHomeRowInfoOverlay()) {
      return _overlayBottom.clamp(0.0, viewportHeight * 0.85);
    }
    final safeTop = MediaQuery.of(context).padding.top;
    final navbarIsTop =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarHeight = navbarIsTop
        ? (PlatformDetection.isTV
            ? 45.0
            : (PlatformDetection.useMobileUi ? 60.0 : 80.0))
        : 0.0;
    final desktopScale = _desktopUiScaleFactor();
    final topPeekSpacing = PlatformDetection.isTV ? (32.0 * desktopScale) : 8.0;
    return (safeTop + navbarHeight + topPeekSpacing).clamp(0.0, viewportHeight * 0.85);
  }

  /// Height of the navbar the rows scroll behind, or zero when it is not
  /// along the bottom.
  double _bottomNavbarInset() => BottomNavInsetScope.maybeOf(context) ?? 0.0;

  List<double> _rowTargetOffsetsForScroll({required bool fullScreenRows}) {
    final maxScrollExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : double.infinity;
    final focusTargetTop = fullScreenRows ? 0.0 : _desktopRowFocusTargetTop();
    if (_cachedRowTargetOffsets.length == _rowTopOffsets.length &&
        _cachedRowTargetFullScreenRows == fullScreenRows &&
        _cachedRowTargetMaxScrollExtent == maxScrollExtent &&
        _cachedRowTargetFocusTop == focusTargetTop) {
      return _cachedRowTargetOffsets;
    }

    final targets = <double>[];
    for (var i = 0; i < _rowTopOffsets.length; i++) {
      targets.add(
        fullScreenRows
            ? (_rowTopOffsets[i] - _tvTargetTopForRow(i)).clamp(
                0.0,
                maxScrollExtent,
              )
            : (_rowTopOffsets[i] - focusTargetTop).clamp(0.0, maxScrollExtent),
      );
    }

    _cachedRowTargetOffsets = targets;
    _cachedRowTargetMaxScrollExtent = maxScrollExtent;
    _cachedRowTargetFullScreenRows = fullScreenRows;
    _cachedRowTargetFocusTop = focusTargetTop;
    return targets;
  }

  int? _focusedRowIndex(FocusNode? node) {
    if (OverlaySheetController.hasOpenSheet || SettingsPanel.isOpenNotifier.value) {
      return _activeFocusedRowIndex;
    }
    if (node == null) return null;
    if (identical(node, _mediaBarFocusNode)) return null;
    return _activeFocusedRowIndex;
  }

  void _onGlobalFocusChanged() {
    if (!mounted) return;
    final isMobileUi = PlatformDetection.useMobileUi;
    final primary = FocusManager.instance.primaryFocus;
    final onMediaBar = identical(primary, _mediaBarFocusNode);
    final onSidebar = _isSidebarFocus;
    final wasOnSidebar = _wasSidebarFocused;
    if (onSidebar && !wasOnSidebar) {
      _holdMediaBarWhileSidebarFocused = identical(
        _lastGlobalPrimaryFocus,
        _mediaBarFocusNode,
      );
    } else if (!onSidebar) {
      _holdMediaBarWhileSidebarFocused = false;
    }
    final hasRowContext = _activeFocusedRowIndex != null || onSidebar;
    final desktopUnfocused = PlatformDetection.isDesktop && !_windowHasFocus;
    final onIdleFocus =
        primary == null ||
        primary is FocusScopeNode ||
        identical(primary, globalShortcutFocusNode);
    final onToolbar = TopToolbar.isFocusedNotifier.value;
    final chromeFocusActive =
        SettingsPanel.isOpenNotifier.value ||
        (!onIdleFocus && !desktopUnfocused && !onMediaBar && !hasRowContext);
    // Ending a row preview and pausing the bar part company at the toolbar.
    // Focus rests there after launch and after a mouse scroll, so pausing for
    // it left the bar silent and still with no way back, while a preview the
    // user has just navigated away from should still end.
    final chromePreviewActive = chromeFocusActive || onSidebar;
    final chromeAudioActive = (chromeFocusActive && !onToolbar) || onSidebar;

    final nextMediaBarVisible = isMobileUi
        ? true
        : (_isMediaBarIncluded() && _isBannerMode()) ||
              onMediaBar ||
              _holdMediaBarWhileSidebarFocused ||
              (_verticalNavInFlight && _mediaBarVisible) ||
              (!onSidebar && _activeFocusedRowIndex == null);
    final chromeChanged =
        _chromeFocusActiveNotifier.value != chromeFocusActive ||
        _chromeAudioActiveNotifier.value != chromeAudioActive;

    if (_mediaBarVisibleNotifier.value != nextMediaBarVisible || chromeChanged) {
      _mediaBarVisible = nextMediaBarVisible;
      _chromeFocusActive = chromeFocusActive;
      _chromeAudioActive = chromeAudioActive;
    }

    if (wasOnSidebar && !onSidebar && _activeFocusedRowIndex != null) {
      final rowIndex = _activeFocusedRowIndex!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_mayRestoreHomeFocus()) return;
        _requestRowFocusFromMemory(rowIndex);
      });
    }

    _wasSidebarFocused = onSidebar;
    _lastGlobalPrimaryFocus = primary;

    if (chromePreviewActive && (chromeChanged || _activePreviewKey != null)) {
      _finishSharedPreview(releaseResources: true);
    }

    if (_infoRevealed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _collapsePinnedInfoIfMediaBarOwnsHero();
      });
    }
  }

  /// The pinned info band belongs to the rows, so collapse it once focus has
  /// left them and the media bar owns the hero again. Otherwise a row item
  /// revealed during start-up stays drawn over the bar's own slide.
  void _collapsePinnedInfoIfMediaBarOwnsHero() {
    if (!_infoRevealed) return;
    if (!_showHomeRowInfoOverlay()) return;
    if (!_isMediaBarIncluded() || _isBannerMode()) return;
    if (_activeFocusedRowIndex != null || _isSidebarFocus) return;
    if (_verticalNavInFlight) return;
    if (OverlaySheetController.hasOpenSheet ||
        SettingsPanel.isOpenNotifier.value) {
      return;
    }
    if (_scrollController.hasClients &&
        _scrollController.offset >= _pinnedInfoCollapseOffset()) {
      return;
    }
    _infoRevealed = false;
  }

  void _onSettingsPanelOpenChanged() {
    final isOpen = SettingsPanel.isOpenNotifier.value;
    _onGlobalFocusChanged();
    if (isOpen) return;
    if (!_isHomeRouteActive()) return;
    if (_activeFocusedRowIndex != null) return;
    if (!_initialFocusResolved) return;
    _initialFocusResolved = false;
    if (mounted) {
      setState(() {});
    }
  }

  bool _isMediaBarEnabledByMode() {
    final mode = widget.prefs.get(UserPreferences.mediaBarMode);
    return UserPreferences.isMediaBarModeEnabled(mode);
  }

  bool _useMedia3InlinePreview() {
    return usesMedia3ForInlinePreview();
  }

  void _onPreviewPrefsChanged() {
    if (!mounted) return;

    _layoutPrefsVersion++;
    _invalidateStaticRowHeightCache();
    _invalidateRowTargetOffsetCache();

    final useMedia3 = _useMedia3InlinePreview();
    if (useMedia3 != _lastMedia3PreviewPreference) {
      _lastMedia3PreviewPreference = useMedia3;
      _finishSharedPreview(releaseResources: true);
      return;
    }

    if (_activePreviewKey == null) {
      return;
    }

    final previewAudioEnabled = widget.prefs.get(
      UserPreferences.previewAudioEnabled,
    );
    final previewVolume = kIsWeb ? 0.0 : (previewAudioEnabled ? 100.0 : 0.0);

    if (_previewUsingMedia3) {
      unawaited(_media3PreviewBackend!.setVolume(previewVolume));
      return;
    }

    final player = _previewPlayer;
    if (player != null) {
      unawaited(player.setVolume(previewVolume));
    }
  }

  void _onMainPlaybackChanged(bool isPlaying) {
    if (isPlaying &&
        _previewUsingMedia3 &&
        _activePreviewKey != null &&
        _isHomeRouteActive()) {
      return;
    }
    if (_mainPlaybackActive == isPlaying) {
      return;
    }
    _mainPlaybackActive = isPlaying;
    if (isPlaying) {
      _finishSharedPreview(releaseResources: true);
    }
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleGlobalHardwareKey);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    if (PlatformDetection.isDesktop) {
      windowManager.addListener(this);
    }
    appRouter.routerDelegate.addListener(_onRouteChanged);
    _lastObservedPath = appRouter.routerDelegate.currentConfiguration.uri.path;
    FocusManager.instance.addListener(_onGlobalFocusChanged);
    SettingsPanel.isOpenNotifier.addListener(_onSettingsPanelOpenChanged);
    LeftSidebar.isFocusedNotifier.addListener(_onGlobalFocusChanged);
    TopToolbar.isFocusedNotifier.addListener(_onGlobalFocusChanged);
    _lastMedia3PreviewPreference = _useMedia3InlinePreview();
    widget.prefs.addListener(_onPreviewPrefsChanged);
    _previousFocusContentFromNavbarCallback =
        NavigationLayout.focusContentFromNavbarNotifier.value;
    NavigationLayout.focusContentFromNavbarNotifier.value =
        _focusContentFromNavbar;
    _mainPlaybackActive = _playbackManager.state.isPlaying;
    _mainPlaybackSub = _playbackManager.state.playingStream.listen(
      _onMainPlaybackChanged,
    );
    _audioArbiter.register(this);
    _activeFocusedRowNotifier.addListener(_updateOffsets);
    _activeFocusedRowNotifier.addListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.addListener(_updateIsScrolledToTop);
    // Settle the initial reading once the rows have laid out.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _updateIsScrolledToTop(),
    );
    widget.viewModel.addListener(_onViewModelChanged);
    widget.mediaBarViewModel.addListener(_onMediaBarStateChanged);
    _lastMediaBarStateRuntime = widget.mediaBarViewModel.state.runtimeType;
    _lastMediaBarItemCount = widget.mediaBarViewModel.state is MediaBarReady
        ? (widget.mediaBarViewModel.state as MediaBarReady).items.length
        : 0;
    if (!_isMediaBarEnabledByMode()) {
      // Seed the revealed state directly. The setter recomputes offsets, which
      // reads MediaQuery, and that is not available yet during initState.
      _infoRevealedNotifier.value = true;
    }
  }

  void _onViewModelChanged() {
    _invalidateStaticRowHeightCache();
    _updateOffsets();
    _resetScrollOnResumeReorder();
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkAllRowsFillViewport();
      _scheduleRowPrefetch();
    });
  }

  /// Snaps Continue Watching/Next Up back to the start when the item that
  /// just resumed jumps to the front of the row, so she isn't left staring
  /// at whatever the row happened to be scrolled to before.
  void _resetScrollOnResumeReorder() {
    for (final row in widget.viewModel.rows) {
      if (row.rowType != HomeRowType.resume &&
          row.rowType != HomeRowType.nextUp) {
        continue;
      }
      final newFirstId = row.items.isNotEmpty ? row.items.first.id : null;
      final previousFirstId = _rowFirstItemIds[row.id];
      _rowFirstItemIds[row.id] = newFirstId;
      if (previousFirstId == null ||
          newFirstId == null ||
          previousFirstId == newFirstId) {
        continue;
      }
      final controller = _rowHorizontalControllers[row.id];
      if (controller != null && controller.hasClients) {
        controller.jumpTo(0);
      }
      _rowHorizontalOffsetsById[row.id] = 0.0;
    }
  }

  void _onMediaBarStateChanged() {
    if (!mounted) return;
    final state = widget.mediaBarViewModel.state;
    final runtime = state.runtimeType;
    final itemCount = state is MediaBarReady ? state.items.length : 0;
    if (runtime == _lastMediaBarStateRuntime &&
        itemCount == _lastMediaBarItemCount) {
      return;
    }
    _lastMediaBarStateRuntime = runtime;
    _lastMediaBarItemCount = itemCount;
    // If the bar leaves the layout while holding focus, its node detaches
    // and focus dies with it, so move focus to content first.
    final barFocusDetaching =
        !_isMediaBarIncluded() && _mediaBarFocusNode.hasFocus;
    _updateOffsets();
    setState(() {});
    if (barFocusDetaching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _homeContentHasRealFocus()) return;
        _focusFirstAvailableHomeTarget();
      });
    }
  }

  void _updateOffsets() {
    if (!mounted) return;
    final rows = widget.viewModel.rows;
    final prefs = widget.prefs;
    final posterSize = (_isHomeRowsStyleV2() && !prefs.containsPreference(UserPreferences.posterSize))
        ? PosterSize.small
        : prefs.get(UserPreferences.posterSize);

    final includeMediaBar = _isMediaBarIncluded();
    final bannerMode = _isBannerMode();
    final showInfoOverlay = _showHomeRowInfoOverlay();
    final safeTop = MediaQuery.of(context).padding.top;
    final navbarIsTop = prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final fullScreenRows = _fullScreenRowsEnabled(prefs);

    final navbarHeight = PlatformDetection.isTV
        ? (fullScreenRows ? 95.0 : (navbarIsTop ? 45.0 : 15.0))
        : (navbarIsTop ? (PlatformDetection.useMobileUi ? 60.0 : 80.0) : (fullScreenRows ? 0.0 : 80.0));

    final listTopPadding = includeMediaBar || showInfoOverlay
        ? 0.0
        : _isHomeRowsStyleV2()
            ? (fullScreenRows ? (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity) : safeTop + navbarHeight + 8)
            : safeTop + 56;

    final infoTopBasePadding = (!PlatformDetection.useMobileUi && navbarHeight == 0) ? 14.0 : 8.0;
    final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
    final desktopScale = _desktopUiScaleFactor();
    final infoAreaHeight = InfoArea.fixedHeight(isMobile: PlatformDetection.useMobileUi, desktopScale: desktopScale);
    final infoBottomPadding = includeMediaBar ? 20.0 : 8.0;
    final infoOverlayPlaceholder = showInfoOverlay ? infoTopPadding + infoAreaHeight + infoBottomPadding : 0.0;

    final overlayBottom = _isHomeRowsStyleV2()
        ? (fullScreenRows ? (navbarHeight > 48.0 ? navbarHeight : 48.0) : navbarHeight)
        : showInfoOverlay
            ? infoTopPadding + infoAreaHeight
            : (fullScreenRows ? safeTop + 48.0 : 0.0);

    final rowExtents = _computeRowExtents(rows, posterSize, prefs);
    final rowTopOffsets = <double>[];
    var currentTop =
        listTopPadding +
        (bannerMode
            ? (_infoRevealed ? infoOverlayPlaceholder : 0.0)
            : infoOverlayPlaceholder);
    if (includeMediaBar) {
      currentTop += _mediaBarHeight();
    }
    final focusedRowSpacing =
        PlatformDetection.isTV && !fullScreenRows && !showInfoOverlay
        ? _focusedRowExtraSpacing * 2
        : 0.0;

    for (var i = 0; i < rowExtents.length; i++) {
      rowTopOffsets.add(currentTop);
      currentTop += rowExtents[i];
      if (i == _activeFocusedRowIndex) {
        currentTop += focusedRowSpacing;
      }
    }

    _invalidateRowTargetOffsetCache();
    _rowTopOffsets = rowTopOffsets;
    _rowExtents = rowExtents;
    _overlayBottom = overlayBottom;
  }

  @override
  AudioProducer get audioProducerId => AudioProducer.inlinePreview;

  @override
  Future<void> onAudioRevoked(RevokeReason reason) async {
    _finishSharedPreview(releaseResources: true);
    try {
      await _media3PreviewBackend?.release();
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final nodes in _libraryGridFocusNodes.values) {
      for (final node in nodes) {
        node.dispose();
      }
    }
    for (final node in _libraryExpandToggleFocusNodes.values) {
      node.dispose();
    }
    HardwareKeyboard.instance.removeHandler(_handleGlobalHardwareKey);
    _rowPrefetchDebounce?.cancel();
    _mobilePressedV2Key.dispose();
    _mouseHoveredV2Key.dispose();
    _settledV2PreviewKey.dispose();
    _audioArbiter.unregister(this);
    appRouter.routerDelegate.removeListener(_onRouteChanged);
    _resizeCheckDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (PlatformDetection.isDesktop) {
      windowManager.removeListener(this);
    }
    FocusManager.instance.removeListener(_onGlobalFocusChanged);
    SettingsPanel.isOpenNotifier.removeListener(_onSettingsPanelOpenChanged);
    LeftSidebar.isFocusedNotifier.removeListener(_onGlobalFocusChanged);
    TopToolbar.isFocusedNotifier.removeListener(_onGlobalFocusChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _scrollOffsetNotifier.dispose();
    _activeFocusedRowNotifier.dispose();
    _v2AdditionalRatingsNotifier.dispose();
    _mediaBarVisibleNotifier.dispose();
    _chromeFocusActiveNotifier.dispose();
    _chromeAudioActiveNotifier.dispose();
    _activePreviewKeyNotifier.dispose();
    _previewReadyNotifier.dispose();
    _isActivelyScrollingNotifier.dispose();
    _infoRevealedNotifier.dispose();
    if (identical(
      NavigationLayout.focusContentFromNavbarNotifier.value,
      _focusContentFromNavbar,
    )) {
      NavigationLayout.focusContentFromNavbarNotifier.value =
          _previousFocusContentFromNavbarCallback;
    }
    _scrollIdleTimer?.cancel();
    _v2ExpansionDwellTimer?.cancel();
    _activeFocusedRowNotifier.removeListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.removeListener(_updateIsScrolledToTop);
    _mediaBarFocusNode.dispose();
    _activeFocusedRowNotifier.removeListener(_updateOffsets);
    widget.viewModel.removeListener(_onViewModelChanged);
    widget.mediaBarViewModel.removeListener(_onMediaBarStateChanged);
    _mainPlaybackSub?.cancel();
    widget.prefs.removeListener(_onPreviewPrefsChanged);
    _rowKeys.clear();
    for (final controller in _rowHorizontalControllers.values) {
      controller.dispose();
    }
    _rowHorizontalControllers.clear();
    _disposeSharedPreview();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive &&
            !PlatformDetection.isDesktop &&
            !PlatformDetection.isWeb);
    _isBackgrounded = isBackground;
    if (isBackground) {
      _rowPrefetchDebounce?.cancel();
      _finishSharedPreview(releaseResources: true);
    }
  }

  @override
  void onWindowBlur() {
    _windowHasFocus = false;
    _onGlobalFocusChanged();
  }

  @override
  void onWindowFocus() {
    _windowHasFocus = true;
    _onGlobalFocusChanged();
    _repairFocusAfterWindowReturn();
  }

  void _repairFocusAfterWindowReturn() {
    if (!_mayRestoreHomeFocus()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_mayRestoreHomeFocus()) return;
      if (FocusManager.instance.primaryFocus != null) return;

      final rowIndex = _activeFocusedRowIndex;
      if (rowIndex != null) {
        final rowState = _rowStateOf(rowIndex);
        if (rowState != null) {
          rowState.requestFocusFromMemory();
          if (FocusManager.instance.primaryFocus != null) {
            return;
          }
        }
      }

      if (_isMediaBarIncluded()) {
        _mediaBarFocusNode.requestFocus();
        if (_mediaBarFocusNode.hasFocus) {
          return;
        }
      }

      _requestFocusToNavbar();
    });
  }

  void _onRouteChanged() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    final wasOnHome = _lastObservedPath?.startsWith(Destinations.home) ?? false;
    _lastObservedPath = path;

    _mainPlaybackActive = _playbackManager.state.isPlaying;

    if (!_isHomeRouteActive()) {
      _finishSharedPreview(releaseResources: true);
      return;
    }

    // Only reset initial focus when entering home from a non-home route
    // (e.g. login, server select). Pop-back from /item should keep the
    // user's previous focus in place.
    if (!wasOnHome) {
      _mainPlaybackActive = _playbackManager.state.isPlaying;
      final shouldRebuild = _initialFocusResolved || _hasEverFocusedHomeContent;
      _initialFocusResolved = false;
      _hasEverFocusedHomeContent = false;
      if (mounted && shouldRebuild) {
        setState(() {});
      }
    }
  }

  bool _shouldRepairInitialFocusAfterMediaBarSync() {
    if (!_initialFocusResolved) return false;
    if (_hasEverFocusedHomeContent) return false;
    if (_isMediaBarIncluded()) return false;
    if (!_isHomeRouteActive()) return false;
    if (SettingsPanel.isOpenNotifier.value) return false;
    if (_activeFocusedRowIndex != null) return false;

    final primary = FocusManager.instance.primaryFocus;
    final primaryContext = primary?.context;
    if (primary == null || primaryContext == null) {
      return true;
    }

    final box = primaryContext.findRenderObject();
    if (box is! RenderBox) {
      return true;
    }

    final global = box.localToGlobal(Offset.zero);
    final navbarPosition = widget.prefs.get(UserPreferences.navbarPosition);
    final isTopNavbarFocus =
        navbarPosition == NavbarPosition.top && global.dy < 140;
    final isLeftSidebarFocus =
        navbarPosition == NavbarPosition.left && global.dx < 240;
    return isTopNavbarFocus || isLeftSidebarFocus;
  }

  static bool _supportsEpisodePreview(AggregatedItem item) {
    return item.type == 'Series' ||
        item.type == 'Movie' ||
        item.type == 'Episode' ||
        item.type == 'Video' ||
        item.type == 'MusicVideo';
  }

  static String _previewKeyFor(AggregatedItem item, [int? rowIndex]) {
    if (rowIndex != null) {
      return '${item.serverId}:${item.id}:$rowIndex';
    }
    return '${item.serverId}:${item.id}';
  }

  MediaServerClient? _clientForItem(AggregatedItem item) {
    final factory = GetIt.instance<MediaServerClientFactory>();
    final fromFactory = factory.getClientIfExists(item.serverId);
    if (fromFactory != null) {
      return fromFactory;
    }

    final active = GetIt.instance<MediaServerClient>();
    final normalizedActive = normalizeServerBaseUrl(active.baseUrl);
    final normalizedServerId = normalizeServerBaseUrl(item.serverId);
    if (normalizedActive.isNotEmpty &&
        normalizedServerId.isNotEmpty &&
        normalizedActive == normalizedServerId) {
      return active;
    }

    return null;
  }

  void _schedulePreview(
    AggregatedItem item, {
    required Duration delay,
    int? rowIndex,
  }) {
    final previewKey = _previewKeyFor(item, rowIndex);
    if (_activePreviewKey == previewKey || _pendingPreviewKey == previewKey) {
      return;
    }

    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    if (_activePreviewKey != null || _pendingPreviewKey != null) {
      _finishSharedPreview();
    }

    if (!widget.prefs.get(UserPreferences.episodePreviewEnabled) ||
        !_supportsEpisodePreview(item) ||
        _chromeFocusActive ||
        _mainPlaybackActive) {
      return;
    }

    late final Timer thisTimer;
    thisTimer = Timer(delay, () async {
      if (!mounted || !_isHomeRouteActive()) {
        return;
      }
      if (!identical(_previewDelayTimer, thisTimer)) {
        return;
      }
      _previewStartScrollOffset = _scrollController.offset;
      _pendingPreviewKey = previewKey;
      await _startSharedPreview(item, previewKey);
    });
    _previewDelayTimer = thisTimer;
  }

  bool _isPreviewRequestActive(int requestId, String? previewKey) {
    return mounted &&
        requestId == _previewRequestId &&
        (previewKey == null ||
            _pendingPreviewKey == previewKey ||
            _activePreviewKey == previewKey) &&
        _isHomeRouteActive();
  }

  void _stopPreviewFor(AggregatedItem item, [int? rowIndex]) {
    final previewKey = _previewKeyFor(item, rowIndex);
    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    if ((_activePreviewKey == previewKey || _pendingPreviewKey == previewKey) &&
        mounted) {
      _finishSharedPreview();
    }
  }

  void _finishSharedPreview({
    bool releaseResources = false,
    bool updateUi = true,
  }) {
    _previewDelayTimer?.cancel();
    _previewDelayTimer = null;
    _previewStopTimer?.cancel();
    _previewStopTimer = null;
    _previewRequestId++;
    if (!kIsWeb) {
      unawaited(_previewPlayer?.setVolume(0));
      _previewPlayer?.stop();
    }
    if (_previewUsingMedia3) {
      _previewUsingMedia3 = false;
      unawaited(_media3PreviewBackend!.release());
      _media3PreviewBackend.resetVolumeState();
    }
    if (_previewUsingAppleTv) {
      _previewUsingAppleTv = false;
      unawaited(_appleTvPreviewPlayer?.setVolume(0));
      unawaited(_appleTvPreviewPlayer?.stop());
    }
    if (releaseResources || kIsWeb) {
      _previewPlayer?.dispose();
      _previewPlayer = null;
      _previewController = null;
      _appleTvPreviewCompletedSub?.cancel();
      _appleTvPreviewCompletedSub = null;
      unawaited(_appleTvPreviewPlayer?.dispose());
      _appleTvPreviewPlayer = null;
    }

    if (_activePreviewKey != null || _previewReady || _pendingPreviewKey != null) {
      _activePreviewKey = null;
      _previewReady = false;
      _pendingPreviewKey = null;
    }
    _stopPreviewEncoding();
    _themeMusicService.setExternalAudioActive(false);
  }

  /// Tells the server to stop the preview's transcode. Scoped to the
  /// preview's own play session, so a running main playback transcode on the
  /// same device is left alone.
  void _stopPreviewEncoding() {
    final client = _previewEncodingClient;
    final playSessionId = _previewPlaySessionId;
    _previewEncodingClient = null;
    _previewPlaySessionId = null;
    if (client == null || playSessionId == null) return;
    unawaited(
      client.playbackApi
          .stopActiveEncodings(
            deviceId: client.deviceInfo.id,
            playSessionId: playSessionId,
          )
          .catchError((_) {}),
    );
  }

  void _disposeSharedPreview() {
    _finishSharedPreview(releaseResources: true, updateUi: false);
  }

  Future<void> _startSharedPreview(
    AggregatedItem item,
    String previewKey,
  ) async {
    final mainPlaybackActive =
        _mainPlaybackActive || _playbackManager.state.isPlaying;
    if (_chromeFocusActive || mainPlaybackActive || !_isHomeRouteActive()) {
      _finishSharedPreview(releaseResources: true);
      return;
    }
    final requestId = ++_previewRequestId;

    _previewStopTimer?.cancel();
    if (kIsWeb) {
      _previewPlayer?.dispose();
      _previewPlayer = null;
      _previewController = null;
    } else {
      _previewPlayer?.stop();
    }
    if (_previewUsingMedia3) {
      await _media3PreviewBackend!.stop();
      _previewUsingMedia3 = false;
    }
    if (_previewUsingAppleTv) {
      await _appleTvPreviewPlayer?.stop();
      _previewUsingAppleTv = false;
    }
    _stopPreviewEncoding();
    _themeMusicService.setExternalAudioActive(true);

    try {
      final client = _clientForItem(item);
      if (client == null) {
        _finishSharedPreview();
        return;
      }
      final target = await _resolvePreviewTargetItem(client, item);
      if (!_isPreviewRequestActive(requestId, null) || target == null) {
        return;
      }

      final seekPosition = _previewSeekPosition(target);
      final playSessionId = '${DateTime.now().microsecondsSinceEpoch}';
      final previewUrl = _buildPreviewUrl(
        client,
        target,
        seekPosition,
        playSessionId,
      );
      final previewUri = Uri.tryParse(previewUrl);
      if (previewUri == null ||
          !previewUri.hasScheme ||
          previewUri.host.isEmpty) {
        _finishSharedPreview();
        return;
      }
      // Remembered so every finish path can tell the server to stop this
      // transcode instead of leaving the job to the idle reaper.
      _previewEncodingClient = client;
      _previewPlaySessionId = playSessionId;

      final previewAudioEnabled = widget.prefs.get(
        UserPreferences.previewAudioEnabled,
      );
      final previewVolume = kIsWeb ? 0.0 : (previewAudioEnabled ? 100.0 : 0.0);
      final useMedia3 = _useMedia3InlinePreview();
      await _audioArbiter.acquire(AudioProducer.inlinePreview);

      if (!_isPreviewRequestActive(requestId, previewKey)) {
        return;
      }

      // Set the key to trigger the video widget once arbiter finishes aquire.
      _activePreviewKey = previewKey;
      _pendingPreviewKey = null;
      _previewReady = false;

      if (useMedia3) {
        _previewUsingMedia3 = true;
        await _media3PreviewBackend!.setVolume(previewVolume);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          return;
        }

        await _media3PreviewBackend
            .play(<String, dynamic>{
              'url': previewUrl,
              'mediaType': 'video',
              'preview': true,
            })
            .timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await _media3PreviewBackend.stop();
          return;
        }
      } else if (PlatformDetection.useApplePreviewPlayer) {
        _previewUsingMedia3 = false;
        _previewUsingAppleTv = true;
        final player = _ensureAppleTvSharedPreviewPlayer();
        await player
            .open(previewUrl, volume: previewVolume, startPosition: seekPosition)
            .timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
        await player.resume();
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
      } else {
        _previewUsingMedia3 = false;
        final player = _ensureSharedPreviewPlayer();
        await player.setVolume(previewVolume);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          return;
        }

        await player.open(Media(previewUrl)).timeout(_previewOpenTimeout);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }

        if (previewAudioEnabled) {
          await player.setVolume(100.0);
          if (!_isPreviewRequestActive(requestId, previewKey)) {
            await player.stop();
            return;
          }
        }

        await player.setPlaylistMode(PlaylistMode.loop);
        if (!_isPreviewRequestActive(requestId, previewKey)) {
          await player.stop();
          return;
        }
      }
      _previewStopTimer = Timer(const Duration(seconds: 30), () {
        if (requestId == _previewRequestId && _activePreviewKey == previewKey) {
          _finishSharedPreview();
        }
      });

      if (_isPreviewRequestActive(requestId, previewKey)) {
        _previewReady = true;
      }
    } catch (_) {
      if (_isPreviewRequestActive(requestId, previewKey)) {
        _finishSharedPreview();
      }
    }
  }

  AppleTvPreviewPlayer _ensureAppleTvSharedPreviewPlayer() {
    final existing = _appleTvPreviewPlayer;
    if (existing != null) {
      return existing;
    }
    final player = AppleTvPreviewPlayer();
    _appleTvPreviewPlayer = player;
    _appleTvPreviewCompletedSub = player.completedStream.listen((_) {
      if (_previewUsingAppleTv) {
        _finishSharedPreview();
      }
    });
    return player;
  }

  Player _ensureSharedPreviewPlayer() {
    final existing = _previewPlayer;
    if (existing != null) {
      return existing;
    }

    final player = Player(
      configuration: const PlayerConfiguration(libass: false),
    );
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        final dynamic native = platform;
        native.setProperty('network-timeout', '120');
      } catch (_) {}
    }
    _previewPlayer = player;
    _previewController = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        hwdec: _homePreviewHwdecSetting(),
      ),
    );
    return player;
  }

  String? _homePreviewHwdecSetting() {
    final hwDecodingEnabled = widget.prefs.get(
      UserPreferences.hardwareDecoding,
    );
    if (!hwDecodingEnabled) {
      return 'no';
    }
    if (PlatformDetection.isAndroid && PlatformDetection.isTV) {
      return 'auto';
    }
    if (PlatformDetection.isLinux) {
      return 'auto-safe';
    }
    return null;
  }

  Future<AggregatedItem?> _resolvePreviewTargetItem(
    MediaServerClient client,
    AggregatedItem item,
  ) async {
    try {
      String targetId = item.id;
      Map<String, dynamic> fallbackRawData = item.rawData;

      if (item.type == 'Series') {
        // try NextUp to respect user progress, and avoid empty folder search
        final nextUpData = await client.itemsApi.getNextUp(
          seriesId: item.id,
          limit: 1,
        );
        final nextUpItems = (nextUpData['Items'] as List?)
            ?.cast<Map<String, dynamic>>()
            .toList();

        if (nextUpItems != null && nextUpItems.isNotEmpty) {
          final nextUp = nextUpItems.first;
          // Skip specials (Season 0) if they appear in Next Up
          if ((nextUp['ParentIndexNumber'] as int?) != 0) {
            targetId = nextUp['Id']?.toString() ?? '';
            fallbackRawData = nextUp;
          }
        }

        // If we still only have the Series ID, we couldn't find a valid episode
        if (targetId == item.id) return null;
      }

      try {
        final itemData = await client.itemsApi.getItem(targetId);
        return AggregatedItem(
          id: targetId,
          serverId: item.serverId,
          rawData: itemData,
        );
      } catch (_) {
        return AggregatedItem(
          id: targetId,
          serverId: item.serverId,
          rawData: fallbackRawData,
        );
      }
    } catch (_) {
      return null;
    }
  }

  Duration _previewSeekPosition(AggregatedItem item) {
    final resume = _playbackPositionFromRaw(item);
    if (resume != null && resume > Duration.zero) {
      // 30.09, Sid: "je reste sur une pochette continuer à regarder... après
      // 3 secondes, ça devient tout noir" - for an item resumed close to
      // its end, seeking the preview transcode straight to that position
      // leaves it almost nothing to actually play. media_kit opens the
      // stream fine (no exception, so the existing catch block never
      // fires) but paints nothing - the preview surface just stays black.
      // Leaving at least 20s of runway keeps the preview showing real
      // content instead of the tail end of the episode.
      final duration = item.runtime;
      if (duration != null && duration > Duration.zero) {
        const minRunway = Duration(seconds: 20);
        if (resume + minRunway >= duration) {
          return duration > minRunway ? duration - minRunway : Duration.zero;
        }
      }
      return resume;
    }

    final duration = item.runtime;
    if (duration != null && duration > Duration.zero) {
      // If the video is shorter than 15 minutes, start at 0 instead of 3 mins
      if (duration < const Duration(minutes: 15)) {
        return Duration.zero;
      }
    }

    return const Duration(minutes: 3);
  }

  Duration? _playbackPositionFromRaw(AggregatedItem item) {
    final userData = item.rawData['UserData'];
    if (userData is! Map) {
      return item.playbackPosition;
    }

    final rawTicks = userData['PlaybackPositionTicks'];
    if (rawTicks is num && rawTicks > 0) {
      return Duration(microseconds: rawTicks.toInt() ~/ 10);
    }

    return item.playbackPosition;
  }

  // 29.09, Sid: "toujours la lecture directe quand je pars depuis
  // 'continuer à regarder'" - tapping a Continue Watching / Next Up card
  // landed on the tapped item's own detail page (an episode's, not even
  // the series') requiring a second tap on Reprendre - the whole point of
  // that row is resuming immediately. Mirrors item_detail_screen.dart's
  // own _playFromChapter almost verbatim (same now-public
  // launchPlayerWhilePreparing/runPlaybackStart/
  // shouldForceTranscodeForDolbyVisionQueue/
  // runWithDolbyVisionStartupFallbackPrompt pipeline every other play
  // button in the app already goes through), just with no explicit
  // media-source selection since this row never offered one.
  Future<void> _playDirectlyFromRow(AggregatedItem item) async {
    final manager = _playbackManager;
    final startPosition = _playbackPositionFromRaw(item) ?? Duration.zero;
    await launchPlayerWhilePreparing(
      context,
      manager: manager,
      destination: Destinations.videoPlayer,
      startPlayback: (launchSession) async {
        // 29.09, Sid: "quand un épisode que j'ai repris grâce à continuer
        // à regarder se termine, ça ne passe pas à l'épisode suivant" -
        // confirmed live (it fell back to the home screen instead).
        // Real cause: this only ever queued the single tapped episode, so
        // PlaybackManager's own auto-advance (queueService.next()) always
        // had nothing to advance to. Mirrors item_detail_screen.dart's
        // 'Episode' case in _playInternal - fetch the rest of the season
        // so there's a real queue to advance through, same as every other
        // episode play button in the app already does.
        final queue = await _episodeQueueForDirectPlay(item);
        if (!context.mounted) return false;
        final startIndex = queue.indexWhere((e) => e.id == item.id);
        final idx = startIndex >= 0 ? startIndex : 0;
        final selected = queue[idx];
        // 30.10: already guarded by the `context.mounted` check right above -
        // the analyzer can't link it to this particular use across the
        // closure boundary, hence the "unrelated mounted check" wording.
        final forceTranscode = await shouldForceTranscodeForDolbyVisionQueue(
          context, // ignore: use_build_context_synchronously
          [selected],
        );
        if (!context.mounted) return false;
        return runWithDolbyVisionStartupFallbackPrompt(
          context, // ignore: use_build_context_synchronously
          manager,
          () => runPlaybackStart(
            launchSession,
            () => manager.playItems(
              queue,
              startIndex: idx,
              startPosition: startPosition,
              enableDirectPlay: !forceTranscode,
              enableDirectStream: !forceTranscode,
            ),
          ),
        );
      },
    );
  }

  /// The rest of the season's episodes, so ending playback has somewhere
  /// real to auto-advance to. Falls back to just [item] alone (no
  /// auto-advance, the previous behavior) when it isn't an episode or the
  /// fetch fails - same try/catch-and-carry-on the reference implementation
  /// in item_detail_screen.dart uses.
  Future<List<AggregatedItem>> _episodeQueueForDirectPlay(
    AggregatedItem item,
  ) async {
    final seriesId = item.seriesId;
    if (item.type != 'Episode' || seriesId == null || seriesId.isEmpty) {
      return [item];
    }
    final client = _clientForItem(item);
    if (client == null) return [item];
    try {
      final data = await client.itemsApi.getEpisodes(
        seriesId,
        seasonId: item.seasonId,
        fields: 'Overview,RunTimeTicks,UserData',
      );
      final rawItems =
          (data['Items'] as List?)
              ?.whereType<Map>()
              .map((raw) => raw.cast<String, dynamic>())
              .toList() ??
          const <Map<String, dynamic>>[];
      final episodes = rawItems
          .where((raw) => (raw['Id']?.toString() ?? '').isNotEmpty)
          .map(
            (raw) => AggregatedItem(
              id: raw['Id']?.toString() ?? '',
              serverId: item.serverId,
              rawData: raw,
            ),
          )
          .where((e) => e.id == item.id || isEligibleNextEpisodeCandidate(e))
          .toList();
      return episodes.isNotEmpty ? episodes : [item];
    } catch (_) {
      return [item];
    }
  }

  String _buildPreviewUrl(
    MediaServerClient client,
    AggregatedItem item,
    Duration startPosition,
    String playSessionId,
  ) {
    if (item.id.isEmpty) return '';

    final baseUri = Uri.tryParse(client.baseUrl.trim());
    if (baseUri == null || !baseUri.hasScheme || baseUri.host.isEmpty) {
      return '';
    }

    final mediaSourceId = item.mediaSources.isNotEmpty
        ? item.mediaSources.first['Id']?.toString()
        : null;
    final audioIndex = _getPreferredAudioIndex(item);
    final startTicks = startPosition.inMicroseconds * 10;
    // AVPlayer never reaches readyToPlay on a growing progressive transcode,
    // so the preview stays blank until the open times out. HLS is the form
    // AVFoundation reads natively, so the Apple preview player asks for the
    // segmented version of the same request.
    final usesHlsPreview = !kIsWeb && PlatformDetection.useApplePreviewPlayer;
    final streamPath = kIsWeb
        ? 'stream.mp4'
        : usesHlsPreview
        ? 'master.m3u8'
        : 'stream';
    final params = <String, String>{
      'Static': 'false',
      // The transcode is registered against these two, and stopping it later
      // looks it up the same way.
      'PlaySessionId': playSessionId,
      if (client.deviceInfo.id.isNotEmpty) 'DeviceId': client.deviceInfo.id,
      'videoCodec': 'h264',
      'audioCodec': 'aac',
      'maxVideoBitDepth': '8',
      'videoBitRate': '4000000',
      'maxWidth': '1280',
      'maxHeight': '720',
      'audioBitRate': '96000',
      'audioChannels': '2',
      'subtitleMethod': 'Drop',
      if (kIsWeb) 'container': 'mp4',
      if (kIsWeb) 'TranscodingContainer': 'mp4',
      // The server copies this into the segment urls it writes and then refuses
      // its own segment for carrying it, so every segment fails. The Apple
      // player seeks to the same offset after it opens instead.
      if (startTicks > 0 && !usesHlsPreview) 'StartTimeTicks': '$startTicks',
      'MediaSourceId': ?mediaSourceId,
      'AudioStreamIndex': ?audioIndex?.toString(),
      if (client.accessToken != null) 'ApiKey': client.accessToken!,
    };

    final normalizedBasePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;
    final fullPath = '$normalizedBasePath/Videos/${item.id}/$streamPath';

    return baseUri.replace(path: fullPath, queryParameters: params).toString();
  }

  int? _getPreferredAudioIndex(AggregatedItem item) {
    final allAudio = item.mediaStreams.where((s) => s['Type'] == 'Audio').toList();
    if (allAudio.isEmpty) return null;

    final preferred = widget.prefs.get(UserPreferences.defaultAudioLanguage).trim();
    List<Map<String, dynamic>> candidates = [];

    // find tracks matching the preferred language
    if (preferred.isNotEmpty) {
      final norm = normalizeLanguage(preferred);
      final iso3 = toIso3Language(norm);
      candidates = allAudio.where((s) {
        final lang = (s['Language'] as String?)?.trim();
        return languageMatchesPreferred(lang, norm, iso3);
      }).toList();
    }

    // if no language matches (or no preference set), use all audio tracks
    final finalPool = candidates.isNotEmpty ? candidates : allAudio;

    // return if only one option remains
    if (finalPool.length == 1) return finalPool.first['Index'] as int?;

    // Tie breaker selection
    // Prefer tracks not marked as Commentary or Audio Description
    // Prefer the track marked as Default
    // Prefer the lowest index
    final bestMatch = finalPool.firstWhere(
          (s) => s['IsCommentary'] != true &&
          s['IsAudioDescription'] != true &&
          s['IsDefault'] == true,
      orElse: () => finalPool.firstWhere(
            (s) => s['IsCommentary'] != true && s['IsAudioDescription'] != true,
        orElse: () => finalPool.first,
      ),
    );

    return bestMatch['Index'] as int?;
  }

  bool _isMediaBarIncluded() {
    if (!_isMediaBarEnabledByMode()) {
      return false;
    }

    final mediaBarState = widget.mediaBarViewModel.state;
    return mediaBarState is MediaBarLoading ||
        mediaBarState is MediaBarError ||
        (mediaBarState is MediaBarReady && mediaBarState.items.isNotEmpty);
  }

  bool _isHomeRouteActive() {
    final path = appRouter.routerDelegate.currentConfiguration.uri.path;
    final onHomePath =
        path == Destinations.home || path.startsWith('${Destinations.home}/');
    if (!onHomePath || !mounted) return false;
    final route = ModalRoute.of(context);
    return route?.isCurrent ?? true;
  }

  bool _mayRestoreHomeFocus() {
    return _isHomeRouteActive() &&
        !SettingsPanel.isOpenNotifier.value &&
        !OverlaySheetController.hasOpenSheet;
  }

  bool _isHomeRowsStyleV2() {
    return widget.prefs.get(UserPreferences.homeRowsStyle) == HomeRowsStyle.v2;
  }

  bool _showHomeRowInfoOverlay() {
    if (PlatformDetection.useMobileUi) {
      return false;
    }
    if (_isHomeRowsStyleV2()) {
      return false;
    }
    return widget.prefs.get(UserPreferences.homeRowInfoOverlay);
  }

  void _prefetchV2FocusedImage(
    AggregatedItem item, {
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
    ImageFetchPriority priority = ImageFetchPriority.normal,
  }) {
    if (!mounted || PlatformDetection.useMobileUi) return;

    if (_v2FocusPrefetchedUrls.length > 800) {
      _v2FocusPrefetchedUrls.clear();
    }

    final requestScale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final imageApi = widget.viewModel.imageApiForServer(item.serverId);
    final url = _resolveV2FocusedImageUrl(
      item,
      imageApi,
      v2ImageHeight,
      useSeriesThumbs,
      requestScale,
      isPrefetch: true,
    );
    if (url == null || url.isEmpty) return;
    if (!_v2FocusPrefetchedUrls.add(url)) return;
    unawaited(
      BoundedNetworkImage.precache(
        context,
        url,
        layoutWidth: v2FocusedWidth,
        maxWidth: MediaCard.decodeMaxWidthFor(v2FocusedWidth / v2ImageHeight),
        priority: priority,
      ).catchError((_) {
        _v2FocusPrefetchedUrls.remove(url);
      }),
    );
  }

  void _prefetchV2FocusNeighbors({
    required HomeRow row,
    required int focusedIndex,
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
  }) {
    final items = row.items;
    for (final offset in const [1, -1]) {
      final i = focusedIndex + offset;
      if (i < 0 || i >= items.length) continue;
      _prefetchV2FocusedImage(
        items[i],
        v2ImageHeight: v2ImageHeight,
        v2FocusedWidth: v2FocusedWidth,
        useSeriesThumbs: useSeriesThumbs,
      );
    }
  }

  /// Rows this far from the focused one warm their lead image when built.
  /// Every row in the cache extent used to, which at a cold start put about
  /// fifteen landscape decodes in the same batch as the visible posters.
  static const _v2LeadPrefetchRowDistance = 2;

  void _prefetchV2RowLeadImage({
    required HomeRow row,
    required int rowIndex,
    required double v2ImageHeight,
    required double v2FocusedWidth,
    required bool useSeriesThumbs,
  }) {
    if (row.isAudio || row.items.isEmpty) return;
    final focusedRow = _activeFocusedRowIndex ?? 0;
    if ((rowIndex - focusedRow).abs() > _v2LeadPrefetchRowDistance) return;
    _prefetchV2FocusedImage(
      row.items.first,
      v2ImageHeight: v2ImageHeight,
      v2FocusedWidth: v2FocusedWidth,
      useSeriesThumbs: useSeriesThumbs,
      priority: ImageFetchPriority.low,
    );
  }

  void _primeV2FocusedRatings(AggregatedItem item) {
    if (!widget.prefs.get(UserPreferences.enableAdditionalRatings)) {
      return;
    }

    final itemKey = _previewKeyFor(item);
    if (_v2AdditionalRatingsByKey.containsKey(itemKey)) {
      return;
    }
    if (_v2RatingsRequests.containsKey(itemKey)) {
      return;
    }

    final request = _loadV2FocusedRatings(item, itemKey).whenComplete(() {
      _v2RatingsRequests.remove(itemKey);
    });
    _v2RatingsRequests[itemKey] = request;
  }

  Future<void> _loadV2FocusedRatings(
    AggregatedItem item,
    String itemKey,
  ) async {
    final clientFactory = GetIt.instance<MediaServerClientFactory>();
    final resolveClient =
        clientFactory.getClientIfExists(item.serverId) ??
        clientFactory.getActiveClient();

    final result = await GetIt.instance<MdbListRepository>().getRatingsForItem(
      item,
      resolveClient: resolveClient,
      episodeRatingsEnabled: widget.prefs.canFetchEpisodeRatings,
    );
    if (!mounted || result == null || result.isEmpty) {
      return;
    }

    _v2AdditionalRatingsNotifier.value = {
      ..._v2AdditionalRatingsByKey,
      itemKey: result,
    };
  }

  double _mediaBarHeight() {
    final size = MediaQuery.sizeOf(context);
    final screenHeight = size.height;
    final screenWidth = size.width;

    if (_isBannerMode()) {
      if (PlatformDetection.isTV) return 320.0;
      if (!PlatformDetection.useMobileUi) return 240.0;
      return 200.0;
    }

    if (_isAyaMode()) {
      return screenHeight * 0.65;
    }

    // 27.09, Sid: "la barre média est trop grande sur TV, elle prend
    // l'entier de l'écran" - confirmed: every non-banner/non-Aya mode
    // (bookshelf/gallery/default) fell into the generic `!useMobileUi`
    // branch below for BOTH desktop and TV, returning the full screen
    // height on both. Desktop wasn't reported as broken, so this only
    // special-cases TV, to the same 65% Aya mode already uses rather than
    // inventing a new fraction.
    // 16.11, Sid : "est-ce que la bannière pourrait être un peu moins haute ?
    // genre 1 tiers de moins ?", puis "page d'accueil, c'est style classique,
    // bannière = moonfin". C'est donc CETTE branche qui la concerne (le mode
    // `moonfin` ne passe ni par _isBannerMode ni par _isAyaMode), et aucune
    // autre - les modes banner/aya/makd sont laissés tels quels.
    // TV : 0.65 -> 0.43.
    if (PlatformDetection.isTV) {
      return screenHeight * 0.43;
    }

    if (!PlatformDetection.useMobileUi) {
      return screenHeight;
    }

    // 17.11, Sid : « je reviens en arrière sur ce que j'ai dit hier. La
    // bannière en mode paysage, faut la modifier aussi. Parce qu'en fait,
    // dans la voiture, je suis tout le temps en paysage. Et la bannière, elle
    // prend l'entier de l'écran. »
    //
    // Le plein écran en paysage partait de l'idée d'un téléphone tourné pour
    // regarder une affiche. Sa box voiture, elle, vit en paysage en
    // permanence sur un écran très bas (719x431 dp) : la bannière y mangeait
    // tout et il ne restait plus rien pour les rangées. Même proportion qu'en
    // portrait, soit environ 160 dp sur sa box - de quoi voir la bannière ET
    // ce qu'il y a dessous.
    final isLandscape = screenWidth > screenHeight;
    if (isLandscape) {
      return screenHeight * 0.37;
    }

    final mediaBarMode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    if (mediaBarMode == UserPreferences.mediaBarModeMakd) {
      return screenHeight * 0.46;
    }

    // 16.11, Sid : "tu peux aussi changer la bannière sur mobile". Même mode
    // `moonfin` que sur TV, en portrait : 0.55 -> 0.37. (Le paysage est
    // traité plus haut, à la même proportion depuis le 17.11.)
    return screenHeight * 0.37;
  }

  bool _isBookshelfMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeBookshelf ||
        mode == UserPreferences.mediaBarModeGallery;
  }

  bool _isBannerMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeBanner;
  }

  bool _isAyaMode() {
    final mode = UserPreferences.normalizeMediaBarMode(
      widget.prefs.get(UserPreferences.mediaBarMode),
    );
    return mode == UserPreferences.mediaBarModeAya;
  }

  double _pinnedInfoCollapseOffset() {
    return (_mediaBarHeight() - (_pinTransitionDistance / 2)).clamp(
      0.0,
      double.infinity,
    );
  }

  Future<void> _revealAndScrollToPinnedInfo({
    bool ignoreScrollCooldown = false,
    bool fromMouseHover = false,
  }) async {
    if (_infoRevealed) return;
    if (!_showHomeRowInfoOverlay()) return;

    final now = DateTime.now();
    if (!ignoreScrollCooldown &&
        _lastScrollTime != null &&
        now.difference(_lastScrollTime!).inMilliseconds < 350) {
      return;
    }

    // The hero belongs to the media bar until the user deliberately moves
    // down into the rows. A tile that takes focus on its own at startup must
    // not paint the info band over it.
    if ((fromMouseHover || !_verticalNavInFlight) &&
        _isMediaBarIncluded() &&
        !_isBannerMode() &&
        _scrollController.hasClients &&
        _scrollController.offset < _pinnedInfoCollapseOffset()) {
      return;
    }

    if (mounted) {
      _infoRevealed = true;
    }
  }

  void _navigateFromMediaBarToNavbar() {
    widget.onItemSelected(
      null,
      preserveBackground: _isAyaMode(),
    );
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      unawaited(
        _scrollController.animateTo(
          0,
          duration: _focusHandoffDuration,
          curve: _focusHandoffCurve,
        ),
      );
    }
    _requestFocusToNavbar();
  }

  void _focusContentFromNavbar() {
    if (!_mayRestoreHomeFocus()) return;

    if (_isMediaBarIncluded()) {
      if (mounted && !_mediaBarVisible) {
        setState(() => _mediaBarVisible = true);
      }
      if (_mediaBarFocusNode.context != null) {
        _mediaBarFocusNode.requestFocus();
      } else {
        _requestMediaBarFocus(force: true);
      }
      return;
    }

    final activeRow = _activeFocusedRowIndex;
    if (activeRow != null && _requestRowFocusFromMemory(activeRow)) {
      return;
    }

    final rows = widget.viewModel.rows;
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      if (!_rowHasFocusableItems(rows[rowIndex])) continue;
      if (_requestRowFocusFromMemory(rowIndex, preferredIndex: 0)) {
        return;
      }
    }

    _ensureInitialHomeFocus(rows);
  }

  void _requestFocusToNavbar({int attempt = 0}) {
    if (!mounted) return;
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) {
      focusNavbar();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final navbarPosition = widget.prefs.get(UserPreferences.navbarPosition);
        final primary = FocusManager.instance.primaryFocus;
        final ctx = primary?.context;
        if (primary != null && ctx != null) {
          final box = ctx.findRenderObject();
          if (box is RenderBox) {
            final global = box.localToGlobal(Offset.zero);
            final isTopNavbarFocus =
                navbarPosition == NavbarPosition.top && global.dy < 120;
            final isLeftSidebarFocus =
                navbarPosition == NavbarPosition.left && global.dx < 220;
            if (isTopNavbarFocus || isLeftSidebarFocus) {
              return;
            }
          }
        }
        if (attempt < 4) {
          _requestFocusToNavbar(attempt: attempt + 1);
        } else {
          // The navbar callback never landed, likely stale or disposed
          // chrome. The content wrappers are all skipTraversal, so
          // directional traversal can't reach the navbar either. Put focus
          // back on content rather than letting it evaporate.
          _focusFirstAvailableHomeTarget(allowNavbarFallback: false);
        }
      });
      return;
    }
    if (attempt < 4) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _requestFocusToNavbar(attempt: attempt + 1);
      });
    } else {
      _focusFirstAvailableHomeTarget(allowNavbarFallback: false);
    }
  }

  Future<void> _moveFocusFromMediaBarToRows() async {
    if (_verticalNavInFlight || !_allowVerticalNavNow()) {
      return;
    }
    if (!_mediaBarFocusNode.hasFocus) {
      return;
    }

    if (!_isMediaBarIncluded()) {
      FocusScope.of(context).nextFocus();
      return;
    }
    _finishSharedPreview(releaseResources: true);
    _suppressNextRowPreviewFromMediaBar = true;
    _forceRevealOnNextRowFocusFromMediaBar = true;
    final isBanner = _isBannerMode();
    if (mounted &&
        _mediaBarVisible &&
        !isBanner &&
        !_isAyaMode() &&
        !_isBookshelfMode()) {
      _mediaBarVisible = false;
    }
    if (!isBanner && _scrollController.hasClients) {
      final offsetAdjustment = _desktopRowFocusTargetTop();
      final target = (_mediaBarHeight() - offsetAdjustment).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      if (_scrollController.offset < target) {
        _verticalNavInFlight = true;
        try {
          await _scrollController.animateTo(
            target,
            duration: _focusHandoffDuration,
            curve: _focusHandoffCurve,
          );
        } finally {
          _verticalNavInFlight = false;
        }
        if (!mounted) return;
      }
    }
    await _focusAdjacentRowItem(widget.viewModel.rows, -1, 1);
  }

  void _onHomeRowTileFocused(AggregatedItem? item) {
    final forceReveal = _forceRevealOnNextRowFocusFromMediaBar;
    _forceRevealOnNextRowFocusFromMediaBar = false;
    widget.onItemSelected(item);
    unawaited(_revealAndScrollToPinnedInfo(ignoreScrollCooldown: forceReveal));
    _finishSharedPreview();
    _suppressNextRowPreviewFromMediaBar = false;
  }

  Future<void> _moveFocusFromRowsToMediaBar() async {
    if (_verticalNavInFlight) {
      return;
    }
    // This path scrolls to the top on its own, so drop the return anchor
    // rather than let the delayed realign pull back down.
    _returnScrollRowId = null;
    _verticalNavInFlight = true;
    try {
      _finishSharedPreview(releaseResources: true);
      widget.onItemSelected(
          null,
          preserveBackground: _isAyaMode(),
      );
      if (mounted) {
        setState(() {
          _infoRevealedNotifier.value = false;
          _mediaBarVisible = true;
          _activeFocusedRowIndex = null;
          _updateOffsets();
        });
      }
      if (!_isMediaBarIncluded()) {
        _navigateFromMediaBarToNavbar();
        return;
      }

      if (_scrollController.hasClients && _scrollController.offset > 0) {
        await _scrollController.animateTo(
          0,
          duration: _focusHandoffDuration,
          curve: _focusHandoffCurve,
        );
      }

      if (!mounted) return;

      final navComplete = Completer<void>();
      late final VoidCallback focusListener;
      focusListener = () {
        if (_mediaBarFocusNode.hasFocus && !navComplete.isCompleted) {
          navComplete.complete();
        }
      };
      _mediaBarFocusNode.addListener(focusListener);

      _requestMediaBarFocus(force: true);

      if (_mediaBarFocusNode.hasFocus && !navComplete.isCompleted) {
        navComplete.complete();
      }

      await navComplete.future.timeout(
        const Duration(milliseconds: 450),
        onTimeout: () {},
      );
      _mediaBarFocusNode.removeListener(focusListener);

      if (mounted && !_mediaBarFocusNode.hasFocus) {
        if (!_mediaBarVisible) {
          setState(() => _mediaBarVisible = true);
        }
        _requestMediaBarFocus(force: true);
      }
    } finally {
      _verticalNavInFlight = false;
    }
  }

  void _requestMediaBarFocus({int attempt = 0, bool force = false}) {
    if (!mounted ||
        (!force && _initialFocusResolved) ||
        !_isMediaBarIncluded()) {
      return;
    }
    if (!_isHomeRouteActive()) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isMediaBarIncluded()) return;
      if (!_isHomeRouteActive()) return;

      if (_mediaBarFocusNode.context == null) {
        if (attempt < 8) {
          Future<void>.delayed(const Duration(milliseconds: 50), () {
            if (!mounted) return;
            _requestMediaBarFocus(attempt: attempt + 1, force: force);
          });
        }
        return;
      }

      _mediaBarFocusNode.requestFocus();
      if (_mediaBarFocusNode.hasFocus) {
        _initialFocusResolved = true;
        return;
      }

      if (attempt < 8) {
        Future<void>.delayed(const Duration(milliseconds: 50), () {
          if (!mounted) return;
          _requestMediaBarFocus(attempt: attempt + 1, force: force);
        });
      }
    });
  }

  GlobalKey _rowKey(int rowIndex) {
    return _rowKeys.putIfAbsent(_rowIdForIndex(rowIndex), () => GlobalKey());
  }

  GlobalKey _rowContainerKey(int rowIndex) {
    return _rowContainerKeys.putIfAbsent(
      _rowIdForIndex(rowIndex),
      () => GlobalKey(),
    );
  }

  String _rowIdForIndex(int rowIndex) {
    final rows = widget.viewModel.rows;
    if (rowIndex >= 0 && rowIndex < rows.length) return rows[rowIndex].id;
    return '__row_$rowIndex';
  }

  ScrollController _rowHorizontalController(int rowIndex) {
    final rowId = _rowIdForIndex(rowIndex);
    return _rowHorizontalControllers.putIfAbsent(rowId, () {
      final controller = ScrollController(
        initialScrollOffset: _rowHorizontalOffsetsById[rowId] ?? 0.0,
      );
      controller.addListener(() => _onRowScrolled(rowId, controller));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeLoadMoreForRow(rowId, controller);
      });
      return controller;
    });
  }

  static const double _loadMoreTriggerDistance = 600.0;

  Timer? _resizeCheckDebounce;

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _resizeCheckDebounce?.cancel();
    _resizeCheckDebounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkAllRowsFillViewport();
      });
    });
  }

  void _onRowScrolled(String rowId, ScrollController controller) {
    if (!controller.hasClients) return;
    _rowHorizontalOffsetsById[rowId] = controller.offset;
    _maybeLoadMoreForRow(rowId, controller);
  }

  void _maybeLoadMoreForRow(String rowId, ScrollController controller) {
    if (!controller.hasClients) return;
    final rowIndex = widget.viewModel.rows.indexWhere((r) => r.id == rowId);
    if (rowIndex < 0) return;
    if (!widget.viewModel.rows[rowIndex].hasMore) return;
    final remaining = controller.position.maxScrollExtent - controller.offset;
    if (remaining <= _loadMoreTriggerDistance) {
      widget.viewModel.loadMoreForRow(rowIndex);
    }
  }

  void _checkAllRowsFillViewport() {
    for (final entry in _rowHorizontalControllers.entries) {
      _maybeLoadMoreForRow(entry.key, entry.value);
    }
  }

  void _scrollHomeRowHorizontal(int rowIndex, double delta) {
    final controller = _rowHorizontalControllers[_rowIdForIndex(rowIndex)];
    if (controller == null || !controller.hasClients) return;

    final target = (controller.offset + delta).clamp(
      0.0,
      controller.position.maxScrollExtent,
    );
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeInOut,
    );
  }

  LockedFocusRowState? _rowStateOf(int rowIndex) {
    return _rowKeys[_rowIdForIndex(rowIndex)]?.currentState
        as LockedFocusRowState?;
  }

  BuildContext? _rowContextOf(int rowIndex) {
    return _rowKeys[_rowIdForIndex(rowIndex)]?.currentContext;
  }

  double _staticRowHeight(int rowIndex) {
    final row = rowIndex < widget.viewModel.rows.length ? widget.viewModel.rows[rowIndex] : null;
    if (row == null) return 0.0;

    final cached = _staticRowHeightCache[rowIndex];
    if (cached != null) {
      return cached;
    }

    final prefs = widget.prefs;
    final posterSize =
        (_isHomeRowsStyleV2() &&
            !prefs.containsPreference(UserPreferences.posterSize))
        ? PosterSize.small
        : prefs.get(UserPreferences.posterSize);

    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    final isRowsV2 = _isRowModern(row, prefs);
    final fullScreenRows = _fullScreenRowsEnabled(prefs);
    final platformScale = _rowPlatformScale(row, desktopScale);

    double childHeight = 0.0;
    if (row.isLoading) {
      if (row.rowType == HomeRowType.libraryTiles) {
        childHeight = _libraryGridChildHeight(row, posterSize);
      } else if (row.rowType == HomeRowType.liveTv ||
          row.rowType == HomeRowType.libraryTilesSmall) {
        final squarePosterSide = _squarePosterSide(posterSize);
        childHeight = squarePosterSide + (56 * metadataScale);
      } else if (isRowsV2) {
        final imageHeight = posterSize.portraitHeight.toDouble() * platformScale * 2;
        final budget = _v2MetadataBudgetFor(row, prefs);
        childHeight = imageHeight + (budget * metadataScale) + (10 * metadataScale);
      } else {
        final imageHeight = posterSize.portraitHeight.toDouble() * platformScale;
        final headroom = _focusHeadroom(
          imageHeight,
          prefs.get(UserPreferences.cardFocusExpansion),
        );
        childHeight =
            imageHeight +
            (_classicCardMetadataHeight * metadataScale) +
            (10 * metadataScale) +
            headroom;
      }
    } else if (row.rowType == HomeRowType.libraryTiles) {
      childHeight = _libraryGridChildHeight(row, posterSize);
    } else if (row.rowType == HomeRowType.liveTv ||
        row.rowType == HomeRowType.libraryTilesSmall) {
      final squarePosterSide = _squarePosterSide(posterSize);
      final headroom = _focusHeadroom(
        squarePosterSide,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      childHeight = squarePosterSide + (56 * metadataScale) + headroom;
    } else {
      final isSeerrRowOverride = _isSeerrFilterRow(row);
      final rowImageType = isSeerrRowOverride
          ? ImageType.thumb
          : (isRowsV2 ? ImageType.poster : _homeRowImageTypeForRow(row, prefs));
      var maxCardHeight = 0.0;
      var maxImageHeight = 0.0;
      if (isRowsV2) {
        final imageHeight = posterSize.portraitHeight.toDouble() * platformScale * 2;
        maxImageHeight = imageHeight;
        final budget = _v2MetadataBudgetFor(row, prefs);
        maxCardHeight = imageHeight + (budget * metadataScale);
      } else {
        for (final item in row.items) {
          final aspectRatio = _aspectRatioForRowItem(item, row, rowImageType);
          final imageHeight = (aspectRatio > 1
              ? posterSize.landscapeHeight.toDouble()
              : posterSize.portraitHeight.toDouble()) * platformScale;
          if (imageHeight > maxImageHeight) maxImageHeight = imageHeight;
          final cardHeight = imageHeight + (_classicCardMetadataHeight * metadataScale);
          if (cardHeight > maxCardHeight) {
            maxCardHeight = cardHeight;
          }
        }
        if (maxCardHeight == 0.0) {
          maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
          maxCardHeight = maxImageHeight + (_classicCardMetadataHeight * metadataScale);
        }
        maxCardHeight += _classicRowPadding(row, prefs);
      }
      final headroom = _focusHeadroom(
        maxImageHeight,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      childHeight = maxCardHeight + (10 * metadataScale) + headroom;
    }

    final subtitle = _rowSubtitle(row, AppLocalizations.of(context));
    final hasSubtitle = subtitle != null &&
        (row.rowType != HomeRowType.liveTv &&
            row.rowType != HomeRowType.libraryTilesSmall);
    final headerPaddingTop = isRowsV2 ? 6.0 : 16.0;
    final headerPaddingBottom = isRowsV2 ? 1.0 : 8.0;
    final titleHeight = 20.0 * metadataScale;
    final subtitleHeight = hasSubtitle ? (18.0 * metadataScale) : 0.0;
    final headerHeight = headerPaddingTop + headerPaddingBottom + titleHeight + subtitleHeight;

    var totalHeight = childHeight + headerHeight;
    if (!fullScreenRows) {
      if (isRowsV2) {
        final customHeight = prefs.get(UserPreferences.modernHomeRowsPadding).toDouble();
        var offset = (customHeight - 400.0).clamp(-40.0, 200.0);
        if (PlatformDetection.useMobileUi) {
          totalHeight += 20.0;
          offset = offset / 2.0;
        } else if (_isLibraryRow(row)) {
          totalHeight += 100.0;
        }
        totalHeight += offset;
      } else if (_isLibraryRow(row)) {
        final classicPadding = prefs
            .get(UserPreferences.classicHomeRowsPadding)
            .toDouble();
        totalHeight += (classicPadding - 10.0).clamp(0.0, 120.0);
      }
    }
    _staticRowHeightCache[rowIndex] = totalHeight;
    return totalHeight;
  }

  double _tvTargetTopForRow(int rowIndex) {
    final defaultTop = _overlayBottom + 8.0;
    final row = rowIndex < widget.viewModel.rows.length ? widget.viewModel.rows[rowIndex] : null;
    if (row == null) return defaultTop;
    final isRowsV2 = _isRowModern(row, widget.prefs);

    final fullScreenRows = _fullScreenRowsEnabled(widget.prefs);
    if (fullScreenRows) {
      final stackRender = context.findRenderObject();
      final viewportHeight = (stackRender is RenderBox && stackRender.hasSize)
          ? stackRender.size.height
          : MediaQuery.sizeOf(context).height;
      final desktopScale = widget.prefs
          .get(UserPreferences.desktopUiScale)
          .scaleFactor;
      final ratingsEnabled =
          widget.prefs.get(UserPreferences.enableAdditionalRatings) as bool? ??
          false;
      final extraHeight = ratingsEnabled ? (32.0 * desktopScale) : 0.0;
      final rowHeight = _staticRowHeight(rowIndex) + extraHeight;

      if (isRowsV2) {
        final targetTop = (viewportHeight - rowHeight) / 2.0;
        return targetTop.clamp(defaultTop, double.infinity);
      }
      return defaultTop;
    }

    if (rowIndex == 0 && _rowTopOffsets.isNotEmpty) {
      if (_isMediaBarIncluded() && !_isBannerMode()) {
        return defaultTop;
      }
      if (!_isMediaBarIncluded() || !isRowsV2) {
        return _rowTopOffsets[0];
      }
    }

    return defaultTop;
  }

  Future<void> _scrollTvRowIntoOverlayBand(int rowIndex) async {
    if (!mounted) return;
    final targetOffset = _restingOffsetForRow(rowIndex);
    if (targetOffset == null) return;
    if ((targetOffset - _scrollController.offset).abs() <= 1.0) return;

    await _scrollController.animateTo(
      targetOffset,
      duration: _focusHandoffDuration,
      curve: _focusHandoffCurve,
    );
  }

  /// The offset [rowIndex] comes to rest at. Picks its band the same way
  /// [_focusAdjacentRowItem] does, so landing here leaves a following d-pad
  /// press or idle snap with nothing to move.
  double? _restingOffsetForRow(int rowIndex) {
    if (!_scrollController.hasClients) return null;
    if (rowIndex < 0 || rowIndex >= _rowTopOffsets.length) return null;
    final useTvBand = _fullScreenRowsEnabled(widget.prefs);
    final targetTop = useTvBand
        ? _tvTargetTopForRow(rowIndex)
        : _desktopRowFocusTargetTop();
    return (_rowTopOffsets[rowIndex] - targetTop).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
  }

  /// Puts the viewport back on the row home was anchored to before a details
  /// route covered it. Restoring focus fires no scroll event, so nothing else
  /// corrects an offset the layout moved out from under: the focused row
  /// spacing drops and returns, banner mode collapses the info placeholder,
  /// the return refresh can delete a row, and the framework's own pop focus
  /// can park the list between the media bar and the first row.
  ///
  /// Always call this a frame late. The focus request only reaches
  /// [_onRowFocusTracked], and so [_updateOffsets], once the focus manager
  /// applies it, and waiting also puts this after the route observer's own
  /// post frame pass so it settles last.
  void _realignScrollAfterReturn() {
    if (!mounted || !_scrollController.hasClients) return;
    if (!_mayRestoreHomeFocus()) return;
    if (_verticalNavInFlight) return;
    if (_mediaBarFocusNode.hasFocus) return;
    // A recent wheel tick means the user has taken over. Deliberately not
    // _isActivelyScrolling, which the pop time scroll sets itself and which
    // would suppress the very correction being made here.
    if (_lastMouseWheelTime != null &&
        DateTime.now().difference(_lastMouseWheelTime!).inMilliseconds < 250) {
      return;
    }

    // By id first, since the return refresh can delete a row and leave any
    // remembered index naming the wrong one.
    final rows = widget.viewModel.rows;
    var rowIndex = _returnScrollRowId == null
        ? -1
        : rows.indexWhere((r) => r.id == _returnScrollRowId);
    if (rowIndex < 0) rowIndex = _activeFocusedRowIndex ?? -1;
    if (rowIndex < 0) return;

    final target = _restingOffsetForRow(rowIndex);
    if (target == null) return;
    if ((target - _scrollController.offset).abs() <= 1.0) return;
    // Jumps rather than animates. These routes transition instantly, so an
    // animation would read as a stray slide, and animateTo would drive
    // _onScroll every tick and re-arm the idle snap.
    _scrollController.jumpTo(target);
  }

  /// Re-focuses the row+item the user was on before opening a details page.
  /// The lightweight return refresh leaves that row and item in place, so this
  /// lands on the exact item (by id, falling back to the remembered index).
  /// TV and leanback restore focus and scroll, desktop realigns scroll only.
  /// Retries while the row settles.
  void restoreReturnFocus({int attempt = 0}) {
    if (!mounted || PlatformDetection.useMobileUi) return;
    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    if (isDesktop) {
      // Desktop keeps its own focus across the pop, and forcing a request
      // here would paint a focus ring at a mouse user. Only the viewport
      // needs putting back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _realignScrollAfterReturn();
      });
      return;
    }
    if (!_mayRestoreHomeFocus()) return;

    if (_returnFocusToMediaBar) {
      if (_isMediaBarIncluded()) {
        unawaited(_moveFocusFromRowsToMediaBar());
        return;
      }
      _returnFocusToMediaBar = false;
    }

    final rowId = _lastFocusedRowId;
    if (rowId == null) return;

    final rows = widget.viewModel.rows;
    final rowIndex = rows.indexWhere((r) => r.id == rowId);
    final ready =
        rowIndex >= 0 &&
        _rowHasFocusableItems(rows[rowIndex]) &&
        _rowStateOf(rowIndex) != null;

    if (ready) {
      final itemId = widget.selectedItemNotifier.value?.id;
      final itemIndex = itemId == null
          ? -1
          : rows[rowIndex].items.indexWhere((i) => i.id == itemId);
      _requestRowFocusFromMemory(
        rowIndex,
        preferredIndex: itemIndex >= 0 ? itemIndex : null,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _realignScrollAfterReturn();
      });
      return;
    }

    if (attempt < 12) {
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        restoreReturnFocus(attempt: attempt + 1);
      });
    } else {
      // The remembered row is gone, likely removed by the return refresh.
      // Land somewhere focusable instead of leaving focus stranded.
      _focusFirstAvailableHomeTarget();
    }
  }

  /// Runs before the pushed route's focus change lands, so the outgoing focus
  /// still reads true here.
  void noteLeavingHome() {
    _returnFocusToMediaBar = _mediaBarFocusNode.hasFocus;
    _returnScrollRowId = null;
    // The media bar return path scrolls itself back to the top.
    if (_returnFocusToMediaBar) return;
    final rowIndex = _activeFocusedRowIndex;
    final rows = widget.viewModel.rows;
    if (rowIndex == null || rowIndex < 0 || rowIndex >= rows.length) return;
    _returnScrollRowId = rows[rowIndex].id;
  }

  /// Points the navbar to content focus bridge back at this live instance,
  /// since an out of order route teardown can leave it targeting a torn-down
  /// home.
  void reassertNavigationCallbacks() {
    NavigationLayout.focusContentFromNavbarNotifier.value =
        _focusContentFromNavbar;
  }

  /// Called after the post-return row refresh lands. The refresh can delete a
  /// row above the anchored one, moving every offset below it while the
  /// scroll position stays put, so re-seat the viewport first. That happens
  /// even when focus is intact, since it is the offset that drifted. If the
  /// refresh removed the row that held focus, focus is now dead and no key
  /// handler will ever run, so re-assert it on TV. Bails whenever anything
  /// real still has focus so it never steals.
  void ensureFocusAfterReturnRefresh() {
    if (!mounted || PlatformDetection.useMobileUi) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mayRestoreHomeFocus()) return;
      if (TopToolbar.isFocusedNotifier.value ||
          LeftSidebar.isFocusedNotifier.value) {
        return;
      }
      _realignScrollAfterReturn();
      // Last chance to use the anchor, so retire it either way.
      _returnScrollRowId = null;
      if (!PlatformDetection.isTV) return;
      if (_homeContentHasRealFocus()) return;
      if (!_focusIsGenuinelyLost()) return;
      if (_returnFocusToMediaBar || _lastFocusedRowId != null) {
        restoreReturnFocus();
      } else {
        _focusFirstAvailableHomeTarget();
      }
    });
  }

  /// Focuses the first available home target: the first focusable row, else
  /// the media bar, else the navbar. [allowNavbarFallback] is false when
  /// called from [_requestFocusToNavbar]'s own fallback, which would
  /// otherwise recurse forever when neither navbar nor content is focusable.
  void _focusFirstAvailableHomeTarget({bool allowNavbarFallback = true}) {
    if (!_mayRestoreHomeFocus()) return;
    final rows = widget.viewModel.rows;
    if (rows.any(_rowHasFocusableItems)) {
      unawaited(_focusAdjacentRowItem(rows, -1, 1));
      return;
    }
    if (_isMediaBarIncluded()) {
      _requestMediaBarFocus(force: true);
      return;
    }
    if (allowNavbarFallback) {
      _requestFocusToNavbar();
    }
  }

  bool _requestRowFocusFromMemory(int rowIndex, {int? preferredIndex}) {
    if (!_mayRestoreHomeFocus()) return false;
    final rows = widget.viewModel.rows;
    if (rowIndex >= 0 &&
        rowIndex < rows.length &&
        rows[rowIndex].rowType == HomeRowType.libraryTiles) {
      return _focusLibraryGridRow(
        rowIndex,
        rows[rowIndex],
        preferredIndex: preferredIndex ?? 0,
      );
    }
    final state = _rowStateOf(rowIndex);
    if (state == null) return false;
    if (preferredIndex != null) {
      state.requestFocusAt(preferredIndex);
    } else {
      state.requestFocusFromMemory();
    }
    return true;
  }

  bool _rowHasFocusableItems(HomeRow row) {
    if (row.isLoading) {
      return false;
    }

    return switch (row.rowType) {
      HomeRowType.liveTv => true,
      _ => row.items.isNotEmpty,
    };
  }

  void _ensureInitialHomeFocus(List<HomeRow> rows, {int attempt = 0}) {
    if (!mounted) {
      return;
    }
    if (PlatformDetection.useMobileUi) {
      _initialFocusResolved = true;
      return;
    }
    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    if (isDesktop) {
      _initialFocusResolved = true;
      return;
    }
    if (_shouldRepairInitialFocusAfterMediaBarSync()) {
      _initialFocusResolved = false;
    }
    if (_initialFocusResolved) {
      return;
    }
    if (!_mayRestoreHomeFocus()) return;

    final mediaBarEnabled = _isMediaBarEnabledByMode();
    final mediaBarState = widget.mediaBarViewModel.state;
    final firstRowIndex = rows.indexWhere(_rowHasFocusableItems);

    if (firstRowIndex > 0 && rows.take(firstRowIndex).any((r) => r.isLoading)) {
      return;
    }

    bool focusMediaBar = false;
    int? focusRowIndex;

    if (mediaBarEnabled) {
      if (mediaBarState is MediaBarReady) {
        if (mediaBarState.items.isNotEmpty) {
          focusMediaBar = true;
        } else if (firstRowIndex != -1) {
          focusRowIndex = firstRowIndex;
        }
      } else if (mediaBarState is MediaBarDisabled ||
          mediaBarState is MediaBarError) {
        if (firstRowIndex != -1) {
          focusRowIndex = firstRowIndex;
        }
      } else {
        return;
      }
    } else if (firstRowIndex != -1) {
      focusRowIndex = firstRowIndex;
    }

    if (!focusMediaBar && focusRowIndex == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _initialFocusResolved) {
        return;
      }
      if (!_mayRestoreHomeFocus()) return;

      if (focusMediaBar) {
        if (_scrollController.hasClients && _scrollController.offset > 0) {
          _scrollController.jumpTo(0);
        }
        _requestMediaBarFocus();
        return;
      }

      final rowIndex = focusRowIndex!;
      if (_isMediaBarIncluded() &&
          _scrollController.hasClients &&
          rowIndex >= 0 &&
          rowIndex < _rowTopOffsets.length) {
        final offsetAdjustment = _desktopRowFocusTargetTop();
        final targetOffset = (_rowTopOffsets[rowIndex] - offsetAdjustment)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        if ((_scrollController.offset - targetOffset).abs() > 10) {
          _scrollController.jumpTo(targetOffset);
        }
      }
      final didRequestFocus = _requestRowFocusFromMemory(rowIndex);
      if (!didRequestFocus) {
        if (attempt < 8) {
          Future<void>.delayed(const Duration(milliseconds: 50), () {
            if (!mounted || _initialFocusResolved || !_mayRestoreHomeFocus()) {
              return;
            }
            _ensureInitialHomeFocus(rows, attempt: attempt + 1);
          });
        }
        return;
      }
      _initialFocusResolved = true;
    });
  }

  String _hubKeyForRow(HomeRow row) => 'home_${row.id}';

  Future<void> _focusAdjacentRowItem(
    List<HomeRow> rows,
    int fromRowIndex,
    int direction,
  ) async {
    if (_verticalNavInFlight) {
      NavDebugLog.log(
        'focusAdjacent from=$fromRowIndex dir=$direction -> SKIPPED, _verticalNavInFlight already true',
      );
      return;
    }
    // The user is moving rows, so the delayed realign on return must not
    // drag them back to the row they arrived on.
    _returnScrollRowId = null;
    _verticalNavInFlight = true;
    final maxRow = rows.length - 1;
    var target = fromRowIndex + direction;
    NavDebugLog.log(
      'focusAdjacent from=$fromRowIndex dir=$direction maxRow=$maxRow firstTarget=$target',
    );
    try {
      while (target >= 0 && target <= maxRow) {
        final candidate = rows[target];
        final hasItems = _rowHasFocusableItems(candidate);
        NavDebugLog.log(
          '  candidate row=$target type=${candidate.rowType} isLoading=${candidate.isLoading} items=${candidate.items.length} hasItems=$hasItems',
        );
        if (hasItems) {
          final targetState = _rowStateOf(target);
          if (targetState == null) {
            final rowId = _rowIdForIndex(target);
            final key = _rowKeys[rowId];
            // 30.09, Sid's debug-panel photo showed this cut off before
            // hasKey/hasContext/widgetType even rendered - the overlay
            // truncates a long line before it wraps. Split short so each
            // piece actually fits on screen.
            NavDebugLog.log('  -> targeting row=$target rowState=NULL');
            NavDebugLog.log('  id=$rowId hasKey=${key != null}');
            NavDebugLog.log('  hasContext=${key?.currentContext != null}');
            NavDebugLog.log('  widget=${key?.currentWidget?.runtimeType}');
          } else {
            NavDebugLog.log('  -> targeting row=$target, rowState=found');
          }
          if (targetState != null) {
            targetState.requestFocusAt(0);
          } else {
            // 01.10 morning, Sid: "quand je remonte, ça me renvoie sur le
            // dernier de mes medias et pas sur le haut" - she wants the
            // grid's first tile (top-left) always, regardless of which
            // direction brought focus there. The 01.10-night fix landing on
            // the LAST tile instead (see below) was a workaround for a
            // then-unfixed scroll-into-view bug, not a deliberate choice of
            // landing tile - that scroll bug was fixed separately later the
            // same night (_rowContextOf(target) ?? _rowContainerKey(target)
            // .currentContext a few hundred lines below), so pinning to 0
            // should no longer need this tile-position workaround.
            final focusedFromMemory = _requestRowFocusFromMemory(
              target,
              preferredIndex: 0,
            );
            if (!focusedFromMemory) {
              // 30.09, Sid's debug panel confirmed hasKey=false/widget=null
              // here for the Modern-only "Derniers ajouts" mystery - the
              // row's LockedFocusRow was never built at all (virtualized
              // off-screen), not a focus-routing bug. Modern's rows are
              // taller than Classic's, so fewer fit the initial viewport -
              // Classic never hit this because row 2 was already built.
              // Scroll it into view first so it actually exists, then retry.
              NavDebugLog.log('  row=$target not built yet, scrolling into view');
              await _scrollTvRowIntoOverlayBand(target);
              final retryState = _rowStateOf(target);
              if (retryState != null) {
                retryState.requestFocusAt(0);
              } else {
                _requestRowFocusFromMemory(target, preferredIndex: 0);
              }
            }
          }

          final navComplete = Completer<void>();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) {
              if (!navComplete.isCompleted) navComplete.complete();
              return;
            }
            // 01.10, Sid: "l'écran ne remonte pas sur mes médias mais
            // reste sur un espace vide et après ça remonte sur continuer
            // à regarder" - _rowContextOf reads _rowKeys, which only
            // LockedFocusRow populates. The libraryTiles grid is a plain
            // Wrap (see _buildLibraryTilesGrid's own comment) and never
            // had a _rowKeys entry at all, so this guard bailed out of
            // the scroll-into-view below unconditionally for that row -
            // focus landed correctly (on whichever tile, invisibly) but
            // the screen never followed it, until the next key press
            // continued on from there and reached a row this guard does
            // recognize. _rowContainerKey is the one _buildLibraryTilesGrid
            // actually attaches (used further down this same function for
            // the real scroll-offset math), so it's the real signal for
            // "is this row built" there.
            final rowCtx =
                _rowContextOf(target) ?? _rowContainerKey(target).currentContext;
            if (rowCtx == null) {
              if (!navComplete.isCompleted) navComplete.complete();
              return;
            }

            final fullScreenRows =
                !PlatformDetection.useMobileUi &&
                widget.prefs.get(UserPreferences.fullScreenRows);
            if (fullScreenRows && _scrollController.hasClients) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_scrollController.hasClients) {
                  if (!navComplete.isCompleted) navComplete.complete();
                  return;
                }
                final innerCtx = _rowContextOf(target);
                if (innerCtx == null) {
                  if (!navComplete.isCompleted) navComplete.complete();
                  return;
                }
                final renderObj = innerCtx.findRenderObject();
                if (renderObj is! RenderBox || !renderObj.hasSize) {
                  if (!navComplete.isCompleted) navComplete.complete();
                  return;
                }
                _scrollTvRowIntoOverlayBand(target).whenComplete(() {
                  if (!navComplete.isCompleted) navComplete.complete();
                });
              });
              return;
            }


            if (_scrollController.hasClients) {
              final rowObj = _rowContainerKey(
                target,
              ).currentContext?.findRenderObject();
              final viewportObj = context.findRenderObject();
              if (rowObj is RenderBox &&
                  rowObj.attached &&
                  viewportObj is RenderBox &&
                  viewportObj.attached) {
                final rowTopInViewport = rowObj
                    .localToGlobal(Offset.zero, ancestor: viewportObj)
                    .dy;
                final targetOffset =
                    (_scrollController.offset +
                            rowTopInViewport -
                            _desktopRowFocusTargetTop())
                        .clamp(0.0, _scrollController.position.maxScrollExtent);
                _scrollController
                    .animateTo(
                      targetOffset,
                      duration: _focusHandoffDuration,
                      curve: _focusHandoffCurve,
                    )
                    .whenComplete(() {
                      if (!navComplete.isCompleted) navComplete.complete();
                    });
                return;
              }
            }

            Scrollable.ensureVisible(
              rowCtx,
              alignment: 0.12,
              duration: _focusHandoffDuration,
              curve: _focusHandoffCurve,
            ).whenComplete(() {
              if (!navComplete.isCompleted) navComplete.complete();
            });
          });
          await navComplete.future.timeout(
            const Duration(milliseconds: 450),
            onTimeout: () {},
          );
          return;
        }
        target += direction;
      }

      NavDebugLog.log(
        '  loop exhausted, no focusable row found in that direction (target=$target, maxRow=$maxRow)',
      );
      if (direction < 0) {
        if (_isMediaBarIncluded()) {
          _verticalNavInFlight = false;
          await _moveFocusFromRowsToMediaBar();
        } else {
          _navigateFromMediaBarToNavbar();
        }
      }
    } finally {
      _verticalNavInFlight = false;
    }
  }

  bool _allowVerticalNavNow() {
    final now = DateTime.now();
    if (_lastVerticalNavAt != null &&
        now.difference(_lastVerticalNavAt!) <
            const Duration(milliseconds: 140)) {
      return false;
    }
    _lastVerticalNavAt = now;
    return true;
  }

  bool _onRowVerticalNavigation({
    required int rowIndex,
    required List<HomeRow> rows,
    required bool isUp,
  }) {
    NavDebugLog.log(
      'onVerticalNav row=$rowIndex ${isUp ? "UP" : "DOWN"} rows.len=${rows.length}',
    );
    _markUserGesture();
    if (!_allowVerticalNavNow()) {
      NavDebugLog.log('  -> throttled by _allowVerticalNavNow(), no-op');
      return true;
    }
    if (isUp) {
      if (rowIndex == 0) {
        if (_isMediaBarIncluded()) {
          unawaited(_moveFocusFromRowsToMediaBar());
        } else {
          _navigateFromMediaBarToNavbar();
        }
      } else {
        unawaited(_focusAdjacentRowItem(rows, rowIndex, -1));
      }
    } else {
      unawaited(_focusAdjacentRowItem(rows, rowIndex, 1));
    }
    return true;
  }

  void _onRowLeftEdge() {
    final navbarIsLeft =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.left;
    if (!navbarIsLeft) return;
    final focusNavbar = NavigationLayout.focusNavbarNotifier.value;
    if (focusNavbar != null) focusNavbar();
  }

  void _onRowFocusTracked(int rowIndex, bool focused) {
    if (!mounted) return;
    if (focused) {
      _hasEverFocusedHomeContent = true;
      if (_activeFocusedRowIndex != rowIndex && _activePreviewKey != null) {
        _finishSharedPreview();
      }
      _activeFocusedRowIndex = rowIndex;
      final rows = widget.viewModel.rows;
      if (rowIndex >= 0 && rowIndex < rows.length) {
        _lastFocusedRowId = rows[rowIndex].id;
      }
      _scheduleRowPrefetch();

      if (!PlatformDetection.useMobileUi &&
          _mediaBarVisible &&
          !_verticalNavInFlight &&
          !_isBannerMode() &&
          !_isAyaMode() &&
          !_isBookshelfMode()) {
        setState(() => _mediaBarVisible = false);
      }
    } else if (_activeFocusedRowIndex == rowIndex) {
      if (_isSidebarFocus) {
        return;
      }
      if (OverlaySheetController.hasOpenSheet || SettingsPanel.isOpenNotifier.value) {
        return;
      }
      if (_activePreviewKey != null) {
        _finishSharedPreview();
      }
      _activeFocusedRowIndex = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _onGlobalFocusChanged();
      });
    }
  }

  KeyEventResult _handleRowsKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (!event.logicalKey.isUpKey) return KeyEventResult.ignored;

    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;

    if (_isMediaBarIncluded()) {
      if (current == _mediaBarFocusNode) return KeyEventResult.ignored;
      unawaited(_moveFocusFromRowsToMediaBar());
      return KeyEventResult.handled;
    }

    if (_activeFocusedRowIndex == 0) {
      _navigateFromMediaBarToNavbar();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// The rows are at the start when nothing has scrolled past and focus hasn't
  /// dropped below the top row. Both have to hold, or Back on TV would leave
  /// the screen while the user is still looking at row three.
  void _updateIsScrolledToTop() {
    if (!mounted) return;
    final scrolledPast =
        _scrollController.hasClients &&
        _scrollController.offset > _kHomeStartThreshold;
    final activeRow = _activeFocusedRowNotifier.value;
    final belowTopRow = _isMediaBarIncluded()
        ? !_mediaBarFocusNode.hasFocus && activeRow != null
        : activeRow != null && activeRow > 0;
    final atStart = !scrolledPast && !belowTopRow;
    if (atStart != _isScrolledToTop) {
      widget.onScrolledToTopChanged?.call(atStart);
    }
  }

  void returnToTop() {
    _returnScrollRowId = null;
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
    // Only carry focus back up if it was down in the rows to begin with. A
    // pointer user who clicked the button has none to carry.
    final hadRowFocus =
        _activeFocusedRowIndex != null || _mediaBarFocusNode.hasFocus;
    _activeFocusedRowIndex = null;
    if (hadRowFocus) {
      if (_isMediaBarIncluded() && _mediaBarFocusNode.context != null) {
        _mediaBarFocusNode.requestFocus();
      } else {
        for (var i = 0; i < widget.viewModel.rows.length; i++) {
          if (!_rowHasFocusableItems(widget.viewModel.rows[i])) continue;
          _rowStateOf(i)?.requestFocusFromMemory();
          break;
        }
      }
    }
    _updateIsScrolledToTop();
  }

  void _onScroll() {
    _lastScrollTime = DateTime.now();
    final offset = _scrollController.offset;
    final previousOffset = _scrollOffset;
    final scrollingUp = offset < previousOffset;
    _updateIsScrolledToTop();

    final isDesktop = !PlatformDetection.isTV && !PlatformDetection.useMobileUi;
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        widget.prefs.get(UserPreferences.fullScreenRows);

    final shouldUpdateActiveRow = isDesktop &&
        _rowTopOffsets.isNotEmpty &&
        _scrollController.hasClients &&
        (_activeFocusedRowIndex == null ||
            (offset - _lastActiveRowOffsetUpdate).abs() >=
                _activeRowRecalcDistance ||
            offset <= 0);
    if (shouldUpdateActiveRow) {
      _lastActiveRowOffsetUpdate = offset;
      double minDiff = double.infinity;
      int? closestRowIndex;

      if (_isMediaBarIncluded()) {
        final mediaBarDiff = offset.abs();
        if (mediaBarDiff < minDiff) {
          minDiff = mediaBarDiff;
          closestRowIndex = null;
        }
      }

      final targets = _rowTargetOffsetsForScroll(fullScreenRows: fullScreenRows);
      for (var i = 0; i < targets.length; i++) {
        final diff = (targets[i] - offset).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closestRowIndex = i;
        }
      }

      if (closestRowIndex != _activeFocusedRowIndex) {
        _activeFocusedRowIndex = closestRowIndex;
        _onGlobalFocusChanged();
      }
    }

    final isMouseScroll =
        _lastMouseWheelTime != null &&
        DateTime.now().difference(_lastMouseWheelTime!).inMilliseconds < 100;

    if (isMouseScroll && isDesktop) {
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && primary != globalShortcutFocusNode) {
        globalShortcutFocusNode?.requestFocus();
      }
    }

    final shouldMarkScrolling = !_isActivelyScrolling;
    if (shouldMarkScrolling) {
      _isActivelyScrolling = true;
    }

    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = Timer(
      Duration(milliseconds: isMouseScroll ? 1000 : 250),
      () {
        if (!mounted) return;
        _isActivelyScrolling = false;
        _snapToNearestRow();
      },
    );
    if (_activePreviewKey != null) {
      final scrollDelta = (offset - _previewStartScrollOffset).abs();
      if (scrollDelta > _previewScrollThreshold) {
        _finishSharedPreview();
        return;
      }
    }

    if (_infoRevealed && _isMediaBarIncluded() && _showHomeRowInfoOverlay()) {
      final collapseOffset = _pinnedInfoCollapseOffset();
      if (scrollingUp && offset < collapseOffset) {
        if (_infoRevealed) {
          _infoRevealed = false;
          _scrollOffset = offset;
        }
        return;
      }
    }

    _scrollOffset = offset;
  }

  void _snapToNearestRow() {
    if (!mounted || !_scrollController.hasClients) return;
    final prefs = widget.prefs;
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    if (!fullScreenRows) return;

    if (_mediaBarFocusNode.hasFocus) return;

    final homeContentHadFocus = _homeContentHasRealFocus();

    if (_activeFocusedRowIndex == null) {
      if (_scrollController.hasClients && _scrollController.offset > 0.0) {
        _scrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
      if (homeContentHadFocus && !_mediaBarFocusNode.hasFocus) {
        _mediaBarFocusNode.requestFocus();
      }
      return;
    }

    final currentOffset = _scrollController.offset;
    double minDiff = double.infinity;
    double bestOffset = currentOffset;
    int bestTargetIndex = 0;

    final List<double> targets = [];
    if (_isMediaBarIncluded()) {
      targets.add(0.0);
    }
    for (var i = 0; i < _rowTopOffsets.length; i++) {
      final targetTop = _tvTargetTopForRow(i);
      targets.add(
        (_rowTopOffsets[i] - targetTop).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        ),
      );
    }

    for (var i = 0; i < targets.length; i++) {
      final target = targets[i];
      final diff = (target - currentOffset).abs();
      if (diff < minDiff) {
        minDiff = diff;
        bestOffset = target;
        bestTargetIndex = i;
      }
    }

    if ((bestOffset - currentOffset).abs() > 1.0) {
      _scrollController.animateTo(
        bestOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }

    if (homeContentHadFocus) {
      final int? bestRowIndex;
      if (_isMediaBarIncluded()) {
        if (bestTargetIndex == 0) {
          bestRowIndex = null;
        } else {
          bestRowIndex = bestTargetIndex - 1;
        }
      } else {
        bestRowIndex = bestTargetIndex;
      }

      if (bestRowIndex == null) {
        if (!_mediaBarFocusNode.hasFocus) {
          _mediaBarFocusNode.requestFocus();
        }
      } else {
        _rowStateOf(bestRowIndex)?.requestFocusFromMemory();
      }
    }
  }

  bool _homeContentHasRealFocus() {
    final homeRowsHaveFocus = _rowKeys.values.any((key) {
      final state = key.currentState;
      return state is LockedFocusRowState && state.hasFocusedItem;
    });
    return homeRowsHaveFocus || _mediaBarFocusNode.hasFocus;
  }

  // True when nothing is focused, focus collapsed to a bare scope after a
  // node was disposed, or the focused node is detached.
  bool _focusIsGenuinelyLost() {
    final primary = FocusManager.instance.primaryFocus;
    return primary == null ||
        primary is FocusScopeNode ||
        primary.context == null;
  }

  bool _handleGlobalHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_isHomeRouteActive()) return false;
    if (!_windowHasFocus) return false;
    if (SettingsPanel.isOpenNotifier.value || OverlaySheetController.hasOpenSheet) return false;
    if (LeftSidebar.isFocusedNotifier.value) return false;
    // Let the focused top navbar handle its own d-pad keys.
    if (TopToolbar.isFocusedNotifier.value) return false;

    if (_homeContentHasRealFocus()) return false;
    if (event.logicalKey.isBackKey) return false;

    // Never steal keys from a live node elsewhere.
    if (!_focusIsGenuinelyLost()) return false;

    final activeRow = _activeFocusedRowIndex;
    if (activeRow != null) {
      final rowState = _rowStateOf(activeRow);
      if (rowState != null) {
        rowState.requestFocusFromMemory();
        return true;
      }
    }
    if (_isMediaBarIncluded() && _mediaBarFocusNode.context != null) {
      _mediaBarFocusNode.requestFocus();
      return true;
    }
    final rows = widget.viewModel.rows;
    for (var i = 0; i < rows.length; i++) {
      if (!_rowHasFocusableItems(rows[i])) continue;
      final rowState = _rowStateOf(i);
      if (rowState != null) {
        rowState.requestFocusFromMemory();
        return true;
      }
    }
    _requestFocusToNavbar();
    return true;
  }

  double _libraryRowExtent(double rowHeight, {double metadataScale = 1.0}) =>
      rowHeight + (34 * metadataScale);

  double _desktopUiScaleFactor() {
    return widget.prefs.get(UserPreferences.desktopUiScale).scaleFactor;
  }

  double _rowPlatformScale(HomeRow row, double desktopScale) {
    final base = PlatformDetection.isTV ? 0.8 * desktopScale : desktopScale;
    if (_isHomeRowsStyleV2() && _isWideArtworkRow(row)) {
      return base * _wideArtworkModernScale;
    }
    return base;
  }

  double _squarePosterSide(PosterSize posterSize) {
    final scaleFactor = _desktopUiScaleFactor();
    final platformScale = PlatformDetection.isTV
        ? 0.8 * scaleFactor
        : scaleFactor;
    return posterSize.portraitHeight.toDouble() * platformScale;
  }

  /// "Mes médias" wraps into a grid instead of scrolling horizontally
  /// forever (Sid, 27.09). Deliberately self-contained: a plain Wrap sized
  /// off the same square tile used by [_buildLibraryButtonsRow], not the
  /// shared V2/classic sizing math every other row type depends on - matches
  /// the existing "library rows size themselves" comment near [_isLibraryRow].
  /// [_buildLibraryTilesGrid] and this height computation MUST stay in sync
  /// (same tile size / spacing) or the outer virtualized list clips or
  /// leaves dead space, since this runs before that method actually renders.
  // 28.10: espacement réel du Wrap, extrait en fonction partagée - était
  // dupliqué en dur (12.0) ici ET dans _libraryGridChildHeight, pendant que
  // le correctif de débordement au focus changeait le vrai espacement du
  // Wrap sans toucher ces deux copies. Le nombre de tuiles par ligne
  // calculé ici tombait alors trop haut, et le D-pad BAS (qui saute
  // directement à l'index i + itemsPerLine) atterrissait sur la mauvaise
  // tuile - signalé par Sid comme un saut "en diagonale".
  // 06.12, Sid ("page d'accueil sur TV : quand j'active la vision de toutes
  // les bibliothèques, le d-pad va en diagonale quand je clique sur bas") -
  // i + itemsPerLine suppose que le calcul théorique du nombre de tuiles par
  // ligne colle au vrai découpage du Wrap, ce qui dérive dès que la largeur
  // réelle d'une tuile ou l'espacement change. Le voisin est donc cherché
  // sur la géométrie réellement affichée : ligne la plus proche dans le sens
  // demandé, puis tuile au centre horizontal le plus proche.
  Rect? _gridTileRect(FocusNode node) {
    final ro = node.context?.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    return ro.localToGlobal(Offset.zero) & ro.size;
  }

  /// Index du voisin de la tuile [i] dans la direction (dx, dy), ou null s'il
  /// n'y en a pas dans la grille. Retourne -2 si la géométrie est indisponible.
  int? _gridNeighbour(List<FocusNode> nodes, int i, {int dx = 0, int dy = 0}) {
    final rects = [for (final n in nodes) _gridTileRect(n)];
    final cur = rects[i];
    if (cur == null) return -2;
    const tol = 4.0;
    int? best;
    double bestPrimary = double.infinity;
    double bestSecondary = double.infinity;
    for (var j = 0; j < nodes.length; j++) {
      final r = rects[j];
      if (j == i || r == null) continue;
      double primary;
      double secondary;
      if (dy != 0) {
        final delta = (r.top - cur.top) * dy;
        if (delta <= tol) continue;
        primary = delta;
        secondary = (r.center.dx - cur.center.dx).abs();
      } else {
        if ((r.top - cur.top).abs() > tol) continue;
        final delta = (r.left - cur.left) * dx;
        if (delta <= tol) continue;
        primary = delta;
        secondary = 0;
      }
      if (primary < bestPrimary - tol ||
          ((primary - bestPrimary).abs() <= tol && secondary < bestSecondary)) {
        best = j;
        bestPrimary = primary;
        bestSecondary = secondary;
      }
    }
    return best;
  }

  double _libraryGridTileSpacing(double tileWidth) => 12.0 + tileWidth * 0.06;

  int _libraryGridItemsPerLine(double availableWidth, double tileWidth) {
    final spacing = _libraryGridTileSpacing(tileWidth);
    final perLine = ((availableWidth + spacing) / (tileWidth + spacing)).floor();
    return perLine < 1 ? 1 : perLine;
  }

  // 26.10, Sid ("choisir lesquels je veux voir, les autres via un bouton
  // voir plus") - les items réellement affichés dans la grille "Mes
  // bibliothèques", avant toute mise en page. Vide (rien choisi) ou
  // dépliée (_showAllLibraryTiles) ou plus aucun id choisi ne correspond
  // à une bibliothèque existante -> tout afficher, comportement actuel
  // inchangé par défaut.
  List<AggregatedItem> _visibleLibraryTiles(HomeRow row) {
    if (row.rowType != HomeRowType.libraryTiles || _showAllLibraryTiles) {
      return row.items;
    }
    final selectedIds = widget.prefs
        .get(UserPreferences.libraryTilesSelectedIds)
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    if (selectedIds.isEmpty) return row.items;
    final visible = row.items
        .where((item) => selectedIds.contains(item.id))
        .toList();
    return visible.isEmpty ? row.items : visible;
  }

  bool _hasHiddenLibraryTiles(HomeRow row) {
    if (row.rowType != HomeRowType.libraryTiles || _showAllLibraryTiles) {
      return false;
    }
    return _visibleLibraryTiles(row).length < row.items.length;
  }

  /// Nombre de cases réellement rendues dans la grille (items visibles + 1
  /// pour la tuile "Voir plus" si des bibliothèques restent masquées) -
  /// doit rester en phase avec [_buildLibraryTilesGrid] (mise en page) ET
  /// [_libraryGridNodesFor] (focus D-pad), sinon la hauteur réservée par le
  /// ListView externe ne correspond plus à ce qui est réellement dessiné.
  int _effectiveLibraryTileCount(HomeRow row) {
    final visible = _visibleLibraryTiles(row);
    final base = visible.isEmpty ? 1 : visible.length;
    return base + (_hasHiddenLibraryTiles(row) ? 1 : 0);
  }

  double _libraryGridChildHeight(HomeRow row, PosterSize posterSize) {
    final metadataScale = _desktopUiScaleFactor();
    final squarePosterSide = _squarePosterSide(posterSize);
    final spacing = _libraryGridTileSpacing(squarePosterSide);
    // 28.10, Sid ("est ce que les vignettes peuvent être rectangulaires au
    // lieu de carrée... et le nom de la bibliothèque écrit dessous et pas
    // dedans, sur le même modèle que continuer à regarder") - squarePosterSide
    // stays the tile's WIDTH (unchanged layout math/items-per-line), but the
    // artwork itself is now a 16:9 thumb like every other row's cards,
    // shorter than the square it replaces. The metadata budget below it was
    // already reserved (56 * metadataScale) even when the label sat inside
    // the square doing nothing with it - now MediaCard's own title actually
    // uses that space.
    final tileImageHeight = squarePosterSide * 9 / 16;
    final tileHeight = tileImageHeight + (56 * metadataScale);
    final availableWidth =
        MediaQuery.sizeOf(context).width - (_kHomeRowLabelInset + 20.0);
    final perLine = _libraryGridItemsPerLine(availableWidth, squarePosterSide);
    final itemCount = _effectiveLibraryTileCount(row);
    final lines = (itemCount / perLine).ceil();
    return lines * tileHeight + (lines - 1) * spacing;
  }

  /// Touch never leaves a card grown, so phones keep the tighter layout.
  double _rowItemSpacing(double itemExtent, bool cardExpansion) =>
      cardExpansion && !PlatformDetection.useMobileUi
      ? MediaCard.focusGap(itemExtent)
      : 12.0;

  double _rowContentHeight(
    HomeRow row,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    if (row.isLoading) {
      return _libraryRowExtent(
        220 * metadataScale,
        metadataScale: metadataScale,
      );
    } else if (row.rowType == HomeRowType.libraryTiles) {
      // 28.09, Sid (TV): the grid wasn't visible at all and blocked
      // scrolling past it - this branch never handled the full-grid row
      // type (only libraryTilesSmall below), so the outer virtualized list
      // reserved a single card's worth of height for what
      // _buildLibraryTilesGrid actually renders as a multi-line Wrap,
      // exactly the "clips or leaves dead space" risk the class comment on
      // _libraryGridItemsPerLine already flagged before this was ever
      // tested on a real TV.
      return _libraryRowExtent(
        _libraryGridChildHeight(row, posterSize),
        metadataScale: metadataScale,
      );
    } else if (row.rowType == HomeRowType.liveTv ||
        row.rowType == HomeRowType.libraryTilesSmall) {
      final squarePosterSide = _squarePosterSide(posterSize);
      final rowHeight = squarePosterSide + (56 * metadataScale);
      return _libraryRowExtent(rowHeight, metadataScale: metadataScale);
    } else {
      final isSeerrRowOverride = _isSeerrFilterRow(row);
      final isRowsV2 = _isRowModern(row, prefs);
      final rowImageType = isSeerrRowOverride
          ? ImageType.thumb
          : (isRowsV2 ? ImageType.poster : _homeRowImageTypeForRow(row, prefs));
      final platformScale = _rowPlatformScale(row, desktopScale);
      var maxCardHeight = 0.0;
      var maxImageHeight = 0.0;
      if (isRowsV2) {
        final imageHeight =
            posterSize.portraitHeight.toDouble() * platformScale * 2;
        maxImageHeight = imageHeight;
        final budget = _v2MetadataBudgetFor(row, prefs);
        maxCardHeight =
            imageHeight + (budget * metadataScale);
      } else {
        for (final item in row.items) {
          final aspectRatio = _aspectRatioForRowItem(item, row, rowImageType);
          final imageHeight =
              (aspectRatio > 1
                  ? posterSize.landscapeHeight.toDouble()
                  : posterSize.portraitHeight.toDouble()) *
              platformScale;
          if (imageHeight > maxImageHeight) maxImageHeight = imageHeight;
          final cardHeight = imageHeight + (_classicCardMetadataHeight * metadataScale);
          if (cardHeight > maxCardHeight) {
            maxCardHeight = cardHeight;
          }
        }
        if (maxCardHeight == 0.0) {
          maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
          maxCardHeight = maxImageHeight + (_classicCardMetadataHeight * metadataScale);
        }
        maxCardHeight += _classicRowPadding(row, prefs);
      }
      final headroom = _focusHeadroom(
        maxImageHeight,
        prefs.get(UserPreferences.cardFocusExpansion),
      );
      return _libraryRowExtent(
        maxCardHeight + headroom,
        metadataScale: metadataScale,
      );
    }
  }

  double _estimatedRowExtent(
    int rowIndex,
    HomeRow row,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    var extent = _staticRowHeight(rowIndex);

    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    if (fullScreenRows) {
      final desktopScale = _desktopUiScaleFactor();
      final viewportHeight = MediaQuery.sizeOf(context).height;
      final safeTop = MediaQuery.paddingOf(context).top;
      final isRowsV2 = _isRowModern(row, prefs);

      final navbarIsTop =
          prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
      final navbarHeight = PlatformDetection.isTV
          ? 95.0
          : (navbarIsTop ? (PlatformDetection.useMobileUi ? 60.0 : 80.0) : 0.0);

      double topOffset;
      if (isRowsV2) {
        topOffset = (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity);
      } else {
        final showInfoOverlay = prefs.get(UserPreferences.homeRowInfoOverlay);
        if (showInfoOverlay) {
          final infoTopBasePadding = (navbarHeight == 0) ? 14.0 : 8.0;
          final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
          final infoAreaHeight = InfoArea.fixedHeight(
            isMobile: false,
            desktopScale: desktopScale,
          );
          topOffset = infoTopPadding + infoAreaHeight + 8.0;
        } else {
          topOffset = safeTop + 56.0;
        }
      }

      final targetExtent = viewportHeight - topOffset;
      if (extent < targetExtent) {
        extent = targetExtent;
      }
    }

    return extent;
  }

  List<double> _computeRowExtents(
    List<HomeRow> rows,
    PosterSize posterSize,
    UserPreferences prefs,
  ) {
    final desktopScale = _desktopUiScaleFactor();
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    final homeRowsStyle = prefs.get(UserPreferences.homeRowsStyle);
    final showInfoOverlay = prefs.get(UserPreferences.homeRowInfoOverlay);
    final navbarPosition = prefs.get(UserPreferences.navbarPosition);
    final viewportHeight = MediaQuery.sizeOf(context).height;

    if (_cachedRowExtents != null &&
        listEquals(_cachedExtentRows, rows) &&
        _cachedExtentPosterSize == posterSize &&
        _cachedExtentDesktopScale == desktopScale &&
        _cachedExtentFullScreenRows == fullScreenRows &&
        _cachedExtentHomeRowsStyle == homeRowsStyle &&
        _cachedExtentShowInfoOverlay == showInfoOverlay &&
        _cachedExtentNavbarPosition == navbarPosition &&
        _cachedExtentViewportHeight == viewportHeight &&
        _cachedExtentPrefsVersion == _layoutPrefsVersion) {
      return _cachedRowExtents!;
    }

    _invalidateStaticRowHeightCache();

    final extents = <double>[];
    for (var i = 0; i < rows.length; i++) {
      extents.add(_estimatedRowExtent(i, rows[i], posterSize, prefs));
    }
    _rowImageUrlCache.clear();
    _cachedExtentRows = rows;
    _cachedExtentPosterSize = posterSize;
    _cachedExtentDesktopScale = desktopScale;
    _cachedExtentFullScreenRows = fullScreenRows;
    _cachedExtentHomeRowsStyle = homeRowsStyle;
    _cachedExtentShowInfoOverlay = showInfoOverlay;
    _cachedExtentNavbarPosition = navbarPosition;
    _cachedExtentViewportHeight = viewportHeight;
    _cachedExtentPrefsVersion = _layoutPrefsVersion;
    _cachedRowExtents = extents;
    return extents;
  }

  String? _cachedRowImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    bool useSeriesThumbs,
    double requestScale, {
    bool isMyMediaRow = false,
  }) {
    // MediaType belongs in the key: a Seerr genre card takes the TMDB genre id
    // as its item id, and a genre in both the movie row and the series row has
    // the same id in each, so the second row would reuse the first row's image.
    //
    // 29-30.09, Sid: "la pochette reste noire [after returning from
    // playback], je dois aller à gauche ou droite pour que ça revienne" -
    // this cache was keyed on item id alone, so once resolved, an item's
    // URL never changed again for the rest of this screen's lifetime even
    // if Emby's own tag for that image changed underneath it (a stale tag
    // can 404 once the old image is gone). Folding the actual tags into the
    // key means a real tag change naturally produces a new key instead of
    // silently reusing a URL that may no longer resolve.
    final key =
        '${item.serverId}|${item.id}|${item.rawData['MediaType']}'
        '|${imageType.index}|${height.round()}'
        '|$useSeriesThumbs|${requestScale.toStringAsFixed(2)}|$isMyMediaRow'
        '|${item.rawData['ImageTags']}|${item.rawData['BackdropImageTags']}'
        '|${item.rawData['ParentThumbImageTag']}'
        '|${item.rawData['ParentBackdropImageTags']}'
        '|${item.rawData['SeriesPrimaryImageTag']}';
    final cached = _rowImageUrlCache[key];
    if (cached != null || _rowImageUrlCache.containsKey(key)) {
      return cached;
    }
    if (_rowImageUrlCache.length > 600) {
      _rowImageUrlCache.clear();
    }
    final url = _resolveRowImageUrl(
      item,
      imageApi,
      height,
      imageType,
      useSeriesThumbs,
      requestScale,
      isMyMediaRow: isMyMediaRow,
    );
    _rowImageUrlCache[key] = url;
    return url;
  }

  /// Library tiles carry a name and nothing else, so they need far less room
  /// under the artwork than a media card.
  static const _libraryTilesMetadataBudget = 38.0;

  bool _isLibraryRow(HomeRow row) =>
      row.rowType == HomeRowType.libraryTilesSmall ||
      row.rowType == HomeRowType.libraryTiles;

  bool _fullScreenRowsEnabled(UserPreferences prefs) =>
      !PlatformDetection.useMobileUi &&
      prefs.get(UserPreferences.fullScreenRows);

  double _v2MetadataBudgetFor(HomeRow row, UserPreferences prefs) =>
      row.rowType == HomeRowType.libraryTiles
      ? _libraryTilesMetadataBudget
      : _v2MetadataHeightBudget(prefs);

  /// Extra room the classic rows setting asks for. Library rows are left out,
  /// since their grid sizes itself and padding there overlaps the next row.
  double _classicRowPadding(HomeRow row, UserPreferences prefs) {
    if (_fullScreenRowsEnabled(prefs) || _isLibraryRow(row)) return 0.0;
    return prefs.get(UserPreferences.classicHomeRowsPadding).toDouble();
  }

  double _v2MetadataHeightBudget(UserPreferences prefs) {
    if (PlatformDetection.useMobileUi) {
      return 50.0;
    }
    final hasAdditionalRatings = prefs.get(
      UserPreferences.enableAdditionalRatings,
    );
    final hasAdditionalRatingsPadding = hasAdditionalRatings ? 8.0 : 0.0;
    final heightBudget = 175.0 + hasAdditionalRatingsPadding;
    return heightBudget;
  }

  Widget _buildShiftedRow({
    required Widget child,
    required int rowIndex,
    required List<double> rowTopOffsets,
    required List<double> rowExtents,
    required bool showInfoOverlay,
    required double overlayBottom,
  }) {
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        widget.prefs.get(UserPreferences.fullScreenRows);
    final isRowsV2 =
        widget.prefs.get(UserPreferences.homeRowsStyle) == HomeRowsStyle.v2;
    final overlayActive = showInfoOverlay && _infoRevealed;
    final fullScreenV2 = isRowsV2 && fullScreenRows;
    final rowExtent = rowExtents[rowIndex];

    var shift = HomeRowShift.none;
    if (overlayActive || fullScreenV2) {
      final focusedRowIndex =
          _focusedRowIndex(FocusManager.instance.primaryFocus) ?? 0;
      final rowViewportTop = rowTopOffsets[rowIndex] - _scrollOffset;
      final isFocusedRow = focusedRowIndex == rowIndex;
      shift = homeRowShiftFor(
        overlayActive: overlayActive,
        fullScreenV2: fullScreenV2,
        classicMode: !fullScreenRows && !isRowsV2,
        isFocusedRow: isFocusedRow,
        rowDistance: (rowIndex - focusedRowIndex).abs(),
        rowViewportTop: rowViewportTop,
        rowExtent: rowExtent,
        viewportHeight: _scrollController.position.viewportDimension,
        overlayBottom: overlayBottom,
        classicClipTop: classicHomeRowOverlayClipTop(
          isFocused: isFocusedRow,
          rowViewportTop: rowViewportTop,
          rowExtent: rowExtent,
          overlayBottom: overlayBottom,
        ),
      );
    }

    // One tree for every case, so a row moving between cases keeps its
    // elements. Each wrapper is inert at its resting value: an Opacity at
    // exactly 1 or 0 makes no layer, a ClipRect with Clip.none doesn't clip,
    // and a FractionalTranslation is a paint offset rather than a layer.
    return IgnorePointer(
      ignoring: shift.ignorePointer,
      child: ClipRect(
        clipBehavior: shift.needsClip ? Clip.hardEdge : Clip.none,
        clipper: shift.clipTop > 0 ? _OverlayTopClipper(shift.clipTop) : null,
        child: FractionalTranslation(
          translation: Offset(
            0,
            rowExtent > 0 && shift.shift > 0 ? -shift.shift / rowExtent : 0,
          ),
          child: Opacity(
            opacity: shift.opacity,
            child: Offstage(
              offstage: shift.hidden,
              child: TickerMode(enabled: !shift.hidden, child: child),
            ),
          ),
        ),
      ),
    );
  }

  String _localizedRowTitle(HomeRow row, AppLocalizations l10n) {
    final merge = widget.prefs.effectiveMergeContinueWatchingNextUp;
    return localizeHomeRowTitle(
      row: row,
      l10n: l10n,
      mergeContinueWatchingAndNextUp: merge,
    );
  }

  String? _rowSubtitle(HomeRow row, AppLocalizations l10n) {
    if (row.id == 'merged_calendar' || row.id == 'radarr_calendar' || row.id == 'sonarr_calendar') {
      return 'Radarr and Sonarr Calendars';
    }
    if (row.id.startsWith('seerr_')) return l10n.seerrDiscoveryRows;
    if (row.id.startsWith('tmdb_')) return 'TMDB Lists';
    if (row.id.startsWith('imdb_')) return 'IMDb List';

    final config = widget.prefs.homeSectionsConfig.firstWhereOrNull((c) => c.stableId == row.id);
    if (config != null && config.pluginSource == HomeSectionPluginSource.custom) {
      Map<String, dynamic> rowConfig = {};
      try {
        rowConfig = jsonDecode(config.pluginAdditionalData ?? '{}') as Map<String, dynamic>;
      } catch (_) {}
      final source = rowConfig['source'] as String? ?? 'imdb';
      final type = rowConfig['type'] as String? ?? 'user_list';
      final sourceLabel = switch (source) {
        'imdb' => 'IMDb',
        'tmdb' => 'TMDB',
        'letterboxd' => 'Letterboxd',
        'mdblist' => 'MDBList',
        _ => source.toUpperCase(),
      };
      final typeLabel = switch (type) {
        'user_list' => source == 'tmdb'
            ? 'List'
            : (source == 'mdblist' ? '' : 'List from URL'),
        'user_diary' => 'Diary',
        'watchlist' => 'Watchlist',
        'films' => 'Complete Films',
        'awards_events' => 'Awards/Events',
        'movie_collection' => 'Collection',
        _ => type,
      };
      return '$sourceLabel $typeLabel'.trim();
    }
    return null;
  }

  Widget _buildHomeInitialLoadingSkeleton({
    required BuildContext context,
    required UserPreferences prefs,
    required PosterSize posterSize,
  }) {
    final safeTop = MediaQuery.of(context).padding.top;
    final desktopScale = _desktopUiScaleFactor();
    final isRowsV2 = _isHomeRowsStyleV2();
    final navbarIsTop =
        prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final tvTopNavbarInset =
        navbarIsTop && PlatformDetection.isTV && !PlatformDetection.useMobileUi
            ? 48.0
            : 0.0;
    final navbarLeftInset = navbarIsTop ? 16.0 + tvTopNavbarInset : 56.0;
    final platformScale = PlatformDetection.isTV
        ? 1.0
        : (PlatformDetection.useMobileUi ? 1.0 : desktopScale);
    final v2ImageHeight =
        posterSize.portraitHeight.toDouble() * platformScale * 2;
    final v2PortraitWidth = v2ImageHeight * (2 / 3);
    final cardWidth = isRowsV2
        ? v2PortraitWidth
        : (posterSize.portraitHeight.toDouble() * platformScale * (2 / 3));
    final imageHeight = isRowsV2
        ? v2ImageHeight
        : (posterSize.portraitHeight.toDouble() * platformScale);

    return SkeletonShimmer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: safeTop + (navbarIsTop ? 70.0 : 24.0),
          bottom: 48.0,
        ),
        children: [
          for (int i = 0; i < 4; i++) ...[
            Padding(
              padding: EdgeInsets.only(
                left: navbarLeftInset + (isRowsV2 ? _kHomeRowLabelInset : 0),
                bottom: 8.0,
                top: i == 0 ? 0 : 24.0,
              ),
              child: SkeletonBox(
                width: 140.0 + (i * 24),
                height: 18,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            SkeletonHomeRow(
              cardWidth: cardWidth,
              imageHeight: imageHeight,
              leadingPadding:
                  navbarLeftInset + (isRowsV2 ? _kHomeRowLabelInset : 0),
              itemSpacing: 14.0,
              isModern: isRowsV2,
              count: 8,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.viewModel.rows;
    // Guard against a stale focused-row index pointing past the end of the
    // (potentially shorter) new row list
    if (_activeFocusedRowIndex != null && _activeFocusedRowIndex! >= rows.length) {
      _activeFocusedRowIndex = null;
    }
    final prefs = widget.prefs;
    final posterSize =
        (_isHomeRowsStyleV2() &&
            !prefs.containsPreference(UserPreferences.posterSize))
        ? PosterSize.small
        : prefs.get(UserPreferences.posterSize);
    final watchedBehavior = prefs.get(UserPreferences.watchedIndicatorBehavior);
    final focusColor = Color(prefs.get(UserPreferences.focusColor).colorValue);
    final cardExpansion = prefs.get(UserPreferences.cardFocusExpansion);
    final useSeriesThumbs = prefs.get(UserPreferences.seriesThumbnailsEnabled);

    if (widget.viewModel.isLoading && rows.isEmpty) {
      return _buildHomeInitialLoadingSkeleton(
        context: context,
        prefs: prefs,
        posterSize: posterSize,
      );
    }

    _updateOffsets();
    final includeMediaBar = _isMediaBarIncluded();
    final bannerMode = _isBannerMode();
    final mediaBarHeight = _mediaBarHeight();
    final showInfoOverlay = _showHomeRowInfoOverlay();
    final safeTop = MediaQuery.of(context).padding.top;
    final desktopScale = _desktopUiScaleFactor();
    final fullScreenRows =
        !PlatformDetection.useMobileUi &&
        prefs.get(UserPreferences.fullScreenRows);
    final navbarIsTop =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final navbarIsLeft = !navbarIsTop;
    final navbarHeight = PlatformDetection.isTV
        ? (fullScreenRows ? 95.0 : (navbarIsTop ? 45.0 : 15.0))
        : (navbarIsTop
              ? (PlatformDetection.useMobileUi ? 60.0 : 80.0)
              : (fullScreenRows ? 0.0 : 80.0));
    final listTopPadding = includeMediaBar || showInfoOverlay
        ? 0.0
        : _isHomeRowsStyleV2()
        ? (fullScreenRows
              ? (safeTop + navbarHeight + 8.0).clamp(56.0, double.infinity)
              : safeTop + navbarHeight + 8)
        : safeTop + 56;
    final tvTopNavbarInset =
        navbarIsTop && PlatformDetection.isTV && !PlatformDetection.useMobileUi
        ? 48.0
        : 0.0;
    final rowLeftInset =
        (navbarIsLeft && !PlatformDetection.useMobileUi
            ? 56.0
            : tvTopNavbarInset) +
        (!PlatformDetection.useMobileUi ? 16.0 : 0.0);
    final infoTopBasePadding =
        (!PlatformDetection.useMobileUi && navbarHeight == 0) ? 14.0 : 8.0;
    final infoTopPadding = safeTop + navbarHeight + infoTopBasePadding;
    final infoAreaHeight = InfoArea.fixedHeight(
      isMobile: PlatformDetection.useMobileUi,
      desktopScale: desktopScale,
    );
    final infoBottomPadding = includeMediaBar ? 20.0 : 8.0;
    // Reserve the info band height up-front so revealing/hiding the InfoArea
    // overlay (a Stack child) does not shift row positions in the ListView.
    final infoOverlayPlaceholder = showInfoOverlay
        ? infoTopPadding + infoAreaHeight + infoBottomPadding
        : 0.0;

    final infoPlaceholderHeightBuilder = bannerMode
        ? ValueListenableBuilder<bool>(
            valueListenable: _infoRevealedNotifier,
            builder: (context, revealed, _) => SizedBox(
              height: revealed ? infoOverlayPlaceholder : 0.0,
            ),
          )
        : SizedBox(height: infoOverlayPlaceholder);

    final overlayBottom = _overlayBottom;
    final rowTopOffsets = _rowTopOffsets;
    final rowExtents = _rowExtents;
    final headerCount = (includeMediaBar ? 1 : 0) + 1;

    final minBottomPadding = _isHomeRowsStyleV2() ? 24.0 : 32.0;
    final double neededBottomPadding;
    if (PlatformDetection.useMobileUi) {
      // Touch moves the list rather than a row at a time, so the room kept
      // below for that reads as blank space here. It only needs to clear the
      // navbar the rows scroll behind.
      neededBottomPadding = minBottomPadding + _bottomNavbarInset();
    } else {
      // Ensure the last row can be scrolled so its top sits just below the
      // info overlay, otherwise scroll targets clamp to maxScrollExtent and
      // rows drift higher in the viewport as the user navigates downward.
      final viewportHeight = MediaQuery.of(context).size.height;
      final lastRowExtent = rowExtents.isEmpty ? 0.0 : rowExtents.last;
      neededBottomPadding =
          (viewportHeight -
                  (overlayBottom + (_isHomeRowsStyleV2() ? 4.0 : 8.0)) -
                  lastRowExtent)
              .clamp(minBottomPadding, double.infinity);
    }

    _ensureInitialHomeFocus(rows);

    if (!widget.viewModel.isLoading && rows.isEmpty && !includeMediaBar) {
      final l10n = AppLocalizations.of(context);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.noHomeRowsLoaded,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.noHomeRowsHint,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () =>
                  widget.viewModel.refresh(preserveExisting: false),
              child: Text(l10n.retryHomeRows),
            ),
          ],
        ),
      );
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _markUserGesture(),
      onPointerSignal: (pointerSignal) {
        if (pointerSignal is PointerScrollEvent) {
          _lastMouseWheelTime = DateTime.now();
          // A wheel tick is the user taking over, so the delayed realign on
          // return must not fight it.
          _returnScrollRowId = null;
        }
      },
      child: Stack(
        children: [
        Positioned.fill(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _handleRowsKeyEvent(event),
            child: ListView.builder(
              controller: _scrollController,
                  padding: EdgeInsets.only(
                    top: listTopPadding,
                    bottom: neededBottomPadding,
                  ),
                  itemCount: rows.length + headerCount,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(600.0),
                  itemBuilder: (context, index) {
                    if (includeMediaBar && index == 0) {
                      return ValueListenableBuilder<bool>(
                        valueListenable: _mediaBarVisibleNotifier,
                        builder: (context, mediaBarVisible, _) {
                          return AnimatedOpacity(
                            duration: _mediaBarFadeDuration,
                            curve: Curves.easeInOutCubic,
                            opacity: mediaBarVisible ? 1.0 : 0.0,
                            child: IgnorePointer(
                              ignoring: !mediaBarVisible,
                              child: ValueListenableBuilder<bool>(
                                valueListenable: widget.isHoverPausedNotifier,
                                builder: (context, isHoverPaused, _) {
                                  return ValueListenableBuilder<bool>(
                                    valueListenable: widget.isScrolledToTopNotifier,
                                    builder: (context, isScrolledToTop, _) {
                                      return ValueListenableBuilder<bool>(
                                        valueListenable: _chromeAudioActiveNotifier,
                                        builder: (context, chromeAudioActive, _) {
                                          // Mobile leaves _isActivelyScrolling out. Nothing listens
                                          // for its idle reset, so a stale true would pin the bar
                                          // paused after scrolling back to the top, and
                                          // isScrolledToTop already covers pausing during a scroll.
                                          final barPaused = isHoverPaused ||
                                              !isScrolledToTop ||
                                              (!PlatformDetection.isMobile &&
                                                  _isActivelyScrolling) ||
                                              chromeAudioActive;

                                          return RepaintBoundary(
                                            child: bannerMode
                                              ? BannerMediaBar(
                                                  viewModel: widget.mediaBarViewModel,
                                                  prefs: prefs,
                                                  height: mediaBarHeight,
                                                  externallyPaused:
                                                      barPaused ||
                                                      !mediaBarVisible ||
                                                      _activePreviewKey != null,
                                                  focusNode: _mediaBarFocusNode,
                                                  onNavigateDown: _moveFocusFromMediaBarToRows,
                                                  onNavigateUp: _navigateFromMediaBarToNavbar,
                                                  onNavigateLeft: navbarIsLeft
                                                      ? _navigateFromMediaBarToNavbar
                                                      : null,
                                                  onOpen: (item) => context.push(
                                                    Destinations.item(
                                                      item.itemId,
                                                      serverId: item.serverId,
                                                    ),
                                                  ),
                                                  onPlay: (item) => context.push(
                                                    Destinations.item(
                                                      item.itemId,
                                                      serverId: item.serverId,
                                                      autoPlay: true,
                                                    ),
                                                  ),
                                                )
                                              : MediaBar(
                                                  viewModel: widget.mediaBarViewModel,
                                                  prefs: prefs,
                                                  externallyPaused:
                                                      barPaused ||
                                                      !mediaBarVisible ||
                                                      _activePreviewKey != null,
                                                  height: mediaBarHeight,
                                                  onNavigateDown: _moveFocusFromMediaBarToRows,
                                                  onNavigateUp: _navigateFromMediaBarToNavbar,
                                                  onNavigateLeft: navbarIsLeft
                                                      ? _navigateFromMediaBarToNavbar
                                                      : null,
                                                  focusNode: _mediaBarFocusNode,
                                                ),
                                          );
                                        },
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      );
                    }
                    final infoIndex = includeMediaBar ? 1 : 0;
                    if (index == infoIndex) {
                      return infoPlaceholderHeightBuilder;
                    }
                    final row = rows[index - headerCount];
                    final rowIndex = index - headerCount;
                    final l10n = AppLocalizations.of(context);
                    late final Widget rowChild;
                    if (row.isLoading) {
                      rowChild = LibraryRow(
                        title: _localizedRowTitle(row, l10n),
                        isLoading: true,
                        children: const [],
                      );
                    } else if (row.rowType == HomeRowType.liveTv) {
                      rowChild = _buildLiveTvRow(
                        row,
                        focusColor,
                        cardExpansion,
                        posterSize: posterSize,
                        rowIndex: rowIndex,
                        rows: rows,
                      );
                    } else if (row.rowType == HomeRowType.libraryTilesSmall) {
                      rowChild = _buildLibraryButtonsRow(
                        row,
                        focusColor,
                        cardExpansion,
                        posterSize: posterSize,
                        rowIndex: rowIndex,
                        rows: rows,
                      );
                    } else {
                      rowChild = _buildMediaRow(
                        row: row,
                        rowIndex: rowIndex,
                        rows: rows,
                        prefs: prefs,
                        posterSize: posterSize,
                        watchedBehavior: watchedBehavior,
                        focusColor: focusColor,
                        cardExpansion: cardExpansion,
                        useSeriesThumbs: useSeriesThumbs,
                        l10n: l10n,
                      );
                    }

                    final contentHeight = _rowContentHeight(row, posterSize, prefs);
                    final targetExtent = rowExtents[rowIndex];
                    final isRowsV2 = _isRowModern(row, prefs);
                    final extraTopPadding = isRowsV2
                        ? ((targetExtent - contentHeight) * 0.1).clamp(0.0, double.infinity)
                        : ((targetExtent - contentHeight) / 2.0).clamp(0.0, double.infinity);

                    final paddedRowChild = extraTopPadding > 0.0
                        ? Padding(
                            padding: EdgeInsets.only(top: extraTopPadding),
                            child: rowChild,
                          )
                        : rowChild;

                    // Padding only bites if rows honour the extent worked out
                    // above, so all of them are pinned to it apart from mobile
                    // full screen rows, which size themselves.
                    final bool lockRowHeight =
                        !PlatformDetection.useMobileUi || !fullScreenRows;

                    if (row.isLoading) {
                      final itemWidget = Padding(
                        padding: EdgeInsets.only(left: rowLeftInset),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _scrollOffsetNotifier,
                          builder: (context, scrollOffset, _) {
                            return _buildShiftedRow(
                              child: paddedRowChild,
                              rowIndex: rowIndex,
                              rowTopOffsets: rowTopOffsets,
                              rowExtents: rowExtents,
                              showInfoOverlay: showInfoOverlay,
                              overlayBottom: overlayBottom,
                            );
                          },
                        ),
                      );
                      if (lockRowHeight) {
                        return SizedBox(
                          height: rowExtents[rowIndex],
                          child: itemWidget,
                        );
                      }
                      return itemWidget;
                    }

                    final itemWidget = Padding(
                      padding: EdgeInsets.only(left: rowLeftInset),
                      child: ValueListenableBuilder<int?>(
                        valueListenable: _activeFocusedRowNotifier,
                        builder: (context, activeRowIndex, _) {
                          return AnimatedPadding(
                            duration: _focusedRowSpacingDuration,
                            curve: Curves.easeOut,
                            padding: EdgeInsets.symmetric(
                              vertical: (PlatformDetection.isTV &&
                                      !fullScreenRows &&
                                      !showInfoOverlay &&
                                      rowIndex == activeRowIndex)
                                  ? _focusedRowExtraSpacing
                                  : 0,
                            ),
                            child: ValueListenableBuilder<double>(
                              valueListenable: _scrollOffsetNotifier,
                              builder: (context, scrollOffset, _) {
                                return _buildShiftedRow(
                                  child: paddedRowChild,
                                  rowIndex: rowIndex,
                                  rowTopOffsets: rowTopOffsets,
                                  rowExtents: rowExtents,
                                  showInfoOverlay: showInfoOverlay,
                                  overlayBottom: overlayBottom,
                                );
                              },
                            ),
                          );
                        },
                      ),
                    );
                    if (lockRowHeight) {
                      return SizedBox(
                        height: rowExtents[rowIndex],
                        child: itemWidget,
                      );
                    }
                    return itemWidget;
                  },
                ),
              ),
            ),
        ValueListenableBuilder<bool>(
          valueListenable: _infoRevealedNotifier,
          builder: (context, infoRevealed, _) {
            if (infoRevealed && showInfoOverlay) {
              return Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      rowLeftInset + _kHomeRowLabelInset,
                      infoTopPadding,
                      16,
                      8,
                    ),
                    child: ValueListenableBuilder<AggregatedItem?>(
                      valueListenable: widget.selectedItemNotifier,
                      builder: (context, selectedItem, _) {
                        return InfoArea(item: selectedItem);
                      },
                    ),
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
        if (_showHomeNavDebugOverlay && PlatformDetection.isTV)
          const NavDebugOverlay(),
      ],
    ),
  );
}

  Widget _buildLiveTvRow(
    HomeRow row,
    Color focusColor,
    bool cardExpansion, {
    required PosterSize posterSize,
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final metadataScale = _desktopUiScaleFactor();
    final squarePosterSide = _squarePosterSide(posterSize);
    final rowHeight = squarePosterSide + (56 * metadataScale);
    final actions = <_LiveTvAction>[
      _LiveTvAction(Icons.tv_rounded, l10n.guide, Destinations.liveTvGuide),
      _LiveTvAction(
        Icons.fiber_manual_record_rounded,
        l10n.recordings,
        Destinations.liveTvRecordings,
      ),
      _LiveTvAction(
        Icons.schedule_rounded,
        l10n.schedule,
        Destinations.liveTvSchedule,
      ),
      _LiveTvAction(
        Icons.movie_creation,
        l10n.series,
        Destinations.liveTvSeriesRecordings,
      ),
    ];
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: actions.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<_LiveTvAction>(
        key: _rowKey(rowIndex),
        items: actions,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: rowHeight,
          itemExtent: squarePosterSide,
          itemSpacing: _rowItemSpacing(squarePosterSide, cardExpansion),
          leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
          clipBehavior: cardExpansion ? Clip.none : Clip.hardEdge,
          padding: const EdgeInsets.fromLTRB(_kHomeRowLabelInset, 5, 20, 5),
          onIndexChanged: (_, _) {
            _onHomeRowTileFocused(null);
          },
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onTap: (_, action) => context.push(action.destination),
          itemBuilder: (ctx, action, idx, isFocused) {
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox.square(
                dimension: squarePosterSide,
                child: GridButtonCard(
                  icon: action.icon,
                  label: action.label,
                  width: squarePosterSide,
                  height: squarePosterSide,
                  focusColor: focusColor,
                  cardFocusExpansion: cardExpansion,
                  externalIsFocused: isFocused,
                  onTap: () => context.push(action.destination),
                ),
              ),
            );
          },
        ),
    );
  }

  Widget _buildLibraryButtonsRow(
    HomeRow row,
    Color focusColor,
    bool cardExpansion, {
    required PosterSize posterSize,
    required int rowIndex,
    required List<HomeRow> rows,
  }) {
    final l10n = AppLocalizations.of(context);
    final metadataScale = _desktopUiScaleFactor();
    final squarePosterSide = _squarePosterSide(posterSize);
    final headroom = _focusHeadroom(squarePosterSide, cardExpansion);
    final rowHeight = squarePosterSide + (56 * metadataScale) + headroom;
    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
          itemKey: _rowItemIdentity,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: rowHeight,
          itemExtent: squarePosterSide,
          itemSpacing: _rowItemSpacing(squarePosterSide, cardExpansion),
          leadingPadding: _isHomeRowsStyleV2() ? _kHomeRowLabelInset : 0,
          clipBehavior: cardExpansion ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.fromLTRB(
            _kHomeRowLabelInset,
            5 + headroom,
            20,
            5,
          ),
          onIndexChanged: (_, item) {
            _onHomeRowTileFocused(item);
          },
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onTap: (_, item) => _navigateToLibrary(context, item),
          onLongPress: (_, item) =>
              showContextMenu(context, item, onChanged: () => setState(() {})),
          itemBuilder: (ctx, item, idx, isFocused) {
            final collectionType =
                (item.rawData['CollectionType'] as String? ?? '').toLowerCase();
            final icon = isGameLibrary(item.id, collectionType, item.name)
                ? gameLibraryIcon
                : iconForCollectionType(collectionType);
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox.square(
                dimension: squarePosterSide,
                child: GridButtonCard(
                  icon: icon,
                  label: item.name,
                  width: squarePosterSide,
                  height: squarePosterSide,
                  focusColor: focusColor,
                  cardFocusExpansion: cardExpansion,
                  externalIsFocused: isFocused,
                  onTap: () => _navigateToLibrary(context, item),
                  onLongPress: () => showContextMenu(
                    context,
                    item,
                    onChanged: () => setState(() {}),
                  ),
                  onSecondaryTap: () => showContextMenu(
                    context,
                    item,
                    onChanged: () => setState(() {}),
                  ),
                ),
              ),
            );
          },
        ),
    );
  }

  /// "Mes médias" as a grid (Sid, 27.09) instead of the endless horizontal
  /// scroll every other row uses. Kept self-contained from [_buildMediaRow]'s
  /// shared V2/classic/preview pipeline - same [GridButtonCard] tile as
  /// [_buildLibraryButtonsRow], just laid out with [Wrap] instead of
  /// [LockedFocusRow]. Height MUST match [_libraryGridChildHeight].
  /// The per-tile focus nodes this row's [GridButtonCard]s attach to, so
  /// D-pad entry/exit from outside the row (see [_focusLibraryGridRow]) has
  /// something concrete to target - a plain [Wrap] has no
  /// [LockedFocusRowState] equivalent the rest of the vertical-nav pipeline
  /// can call in to.
  List<FocusNode> _libraryGridNodesFor(HomeRow row) {
    // 26.10 : compte EFFECTIF (items visibles + tuile "Voir plus"
    // éventuelle), pas row.items.length - voir _effectiveLibraryTileCount.
    final count = _effectiveLibraryTileCount(row);
    final existing = _libraryGridFocusNodes[row.id];
    if (existing != null && existing.length == count) {
      return existing;
    }
    for (final node in existing ?? const <FocusNode>[]) {
      node.dispose();
    }
    final nodes = List<FocusNode>.generate(
      count,
      (i) => FocusNode(debugLabel: 'LibraryGridTile:${row.id}:$i'),
    );
    _libraryGridFocusNodes[row.id] = nodes;
    return nodes;
  }

  FocusNode _libraryExpandToggleNodeFor(String rowId) {
    return _libraryExpandToggleFocusNodes.putIfAbsent(
      rowId,
      () => FocusNode(debugLabel: 'LibraryExpandToggle:$rowId'),
    );
  }

  /// Entry point for this row from outside (D-pad down from the row above,
  /// up from the row below, or the initial-focus/return-from-memory paths) -
  /// the libraryTiles counterpart to a [LockedFocusRowState]'s
  /// requestFocusAt/requestFocusFromMemory.
  bool _focusLibraryGridRow(
    int rowIndex,
    HomeRow row, {
    int preferredIndex = 0,
  }) {
    if (row.items.isEmpty) return false;
    final nodes = _libraryGridNodesFor(row);
    final clamped = preferredIndex.clamp(0, nodes.length - 1);
    nodes[clamped].requestFocus();
    return true;
  }

  Widget _buildLibraryTilesGrid({
    required HomeRow row,
    required int rowIndex,
    required List<HomeRow> rows,
    required PosterSize posterSize,
    required Color focusColor,
    required bool cardExpansion,
    required AppLocalizations l10n,
  }) {
    final squarePosterSide = _squarePosterSide(posterSize);
    final childHeight = _libraryGridChildHeight(row, posterSize);
    final nodes = _libraryGridNodesFor(row);
    final visibleItems = _visibleLibraryTiles(row);
    final hasHidden = _hasHiddenLibraryTiles(row);
    final hiddenCount = row.items.length - visibleItems.length;
    // 29.09, Sid: "toujours pas le pad gauche pour atteindre la barre de
    // navigation" - this grid never had any left-edge handling at all
    // (only UP/DOWN were wired tonight), unlike every GridView-based
    // screen's crossAxisCount-based version of the same fix. Wrap has no
    // fixed column count of its own, so this reuses the same per-line
    // count _libraryGridChildHeight already computes for layout, to find
    // which tiles sit in the first visual column.
    final availableWidth =
        MediaQuery.sizeOf(context).width - (_kHomeRowLabelInset + 20.0);
    final itemsPerLine = _libraryGridItemsPerLine(
      availableWidth,
      squarePosterSide,
    );
    // 26.10 : extrait en fonction (était un closure inline dupliqué par
    // tuile) pour pouvoir câbler EXACTEMENT la même nav D-pad sur la
    // nouvelle tuile "Voir plus" (index = visibleItems.length) sans
    // dupliquer ~80 lignes de logique gauche/droite/haut/bas.
    KeyEventResult Function(FocusNode, KeyEvent) buildKeyHandler(int i) {
      return (node, event) {
        if (!PlatformDetection.isTV || !event.isActionable) {
          return KeyEventResult.ignored;
        }
                  // 01.10, Sid: "Si je clique à droite depuis pepette
                  // series, ca part en diagonale sur carba old" - LEFT/
                  // RIGHT had no explicit handling at all here (only the
                  // line-start -> navbar escape below), so every other
                  // left/right press fell through to Flutter's default
                  // geometric focus traversal, which jumps by nearest
                  // on-screen rectangle rather than by grid position - the
                  // diagonal jumps. Same fix as UP/DOWN got tonight: try
                  // the neighbour tile in this same Wrap first.
                  if (event.logicalKey.isLeftKey) {
                    final leftGeo = _gridNeighbour(nodes, i, dx: -1);
                    final atLineStart = leftGeo == -2
                        ? itemsPerLine > 0 && i % itemsPerLine == 0
                        : leftGeo == null;
                    if (atLineStart) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i LEFT at line start -> navbar',
                      );
                      NavigationLayout.focusNavbar();
                      // Swallow either way (success or not) - same
                      // anti-diagonal-jump reasoning as the RIGHT/line-end
                      // case below.
                      return KeyEventResult.handled;
                    }
                    final withinGrid = leftGeo == -2 ? i - 1 : leftGeo!;
                    if (withinGrid >= 0) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i LEFT -> tile=$withinGrid (same grid)',
                      );
                      nodes[withinGrid].requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey.isRightKey) {
                    final rightGeo = _gridNeighbour(nodes, i, dx: 1);
                    final atLineEnd = rightGeo == -2
                        ? itemsPerLine > 0 &&
                              i % itemsPerLine == itemsPerLine - 1
                        : rightGeo == null;
                    final withinGrid = rightGeo == -2 ? i + 1 : (rightGeo ?? -1);
                    if (!atLineEnd &&
                        withinGrid >= 0 &&
                        withinGrid < nodes.length) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i RIGHT -> tile=$withinGrid (same grid)',
                      );
                      nodes[withinGrid].requestFocus();
                      return KeyEventResult.handled;
                    }
                    // Nothing to the right within this grid (line end, or
                    // the very last tile) - swallow the key rather than
                    // let the default traversal jump somewhere unrelated.
                    return KeyEventResult.handled;
                  }
                  // 01.10, Sid: "ça passe direct de pepette séries à séries
                  // ajouts récents sans aller sur la deuxième ligne de la
                  // grille" - confirmed tile-by-tile via NavDebugLog: UP/DOWN
                  // always escaped straight to the adjacent HomeRow via
                  // _onRowVerticalNavigation, regardless of which tile sent
                  // the key - itemsPerLine was already computed right above
                  // (for the left-edge/navbar case) but never used here, so
                  // a tile directly above/below in this same Wrap was never
                  // tried first.
                  if (event.logicalKey.isUpKey) {
                    final geo = _gridNeighbour(nodes, i, dy: -1);
                    final withinGrid = geo == -2 ? i - itemsPerLine : geo;
                    if (withinGrid != null &&
                        withinGrid >= 0 &&
                        withinGrid < nodes.length) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i UP -> tile=$withinGrid (same grid)',
                      );
                      nodes[withinGrid].requestFocus();
                      return KeyEventResult.handled;
                    }
                    // 29.10, Sid ("chevron sur TV, je sais pas comment
                    // l'atteindre avec la télécommande") - top row of the
                    // grid: land on the chevron first when it's showing,
                    // instead of skipping straight past it to the row
                    // above (its own UP handler escapes from there).
                    if (hasHidden || _showAllLibraryTiles) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i UP -> expand toggle',
                      );
                      _libraryExpandToggleNodeFor(row.id).requestFocus();
                      return KeyEventResult.handled;
                    }
                    NavDebugLog.log(
                      'libraryGrid[$rowIndex] tile=$i UP key received',
                    );
                    final handled = _onRowVerticalNavigation(
                      rowIndex: rowIndex,
                      rows: rows,
                      isUp: true,
                    );
                    return handled
                        ? KeyEventResult.handled
                        : KeyEventResult.ignored;
                  }
                  if (event.logicalKey.isDownKey) {
                    final geo = _gridNeighbour(nodes, i, dy: 1);
                    final withinGrid = geo == -2 ? i + itemsPerLine : geo;
                    if (withinGrid != null &&
                        withinGrid >= 0 &&
                        withinGrid < nodes.length) {
                      NavDebugLog.log(
                        'libraryGrid[$rowIndex] tile=$i DOWN -> tile=$withinGrid (same grid)',
                      );
                      nodes[withinGrid].requestFocus();
                      return KeyEventResult.handled;
                    }
                    NavDebugLog.log(
                      'libraryGrid[$rowIndex] tile=$i DOWN key received',
                    );
                    final handled = _onRowVerticalNavigation(
                      rowIndex: rowIndex,
                      rows: rows,
                      isUp: false,
                    );
                    return handled
                        ? KeyEventResult.handled
                        : KeyEventResult.ignored;
                  }
        return KeyEventResult.ignored;
      };
    }

    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: childHeight,
      trailing: (hasHidden || _showAllLibraryTiles)
          ? _LibraryExpandToggle(
              focusNode: _libraryExpandToggleNodeFor(row.id),
              expanded: _showAllLibraryTiles,
              onToggle: () =>
                  _setShowAllLibraryTiles(!_showAllLibraryTiles),
              onEscapeUp: () => _onRowVerticalNavigation(
                rowIndex: rowIndex,
                rows: rows,
                isUp: true,
              ),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_kHomeRowLabelInset, 5, 20, 5),
        child: Wrap(
          // 28.10, Sid ("quand je clique sur + pour voir toutes mes
          // bibliothèques, ça se marche dessus les zones") - GridButtonCard
          // grandit de 5% au focus (AnimatedScale, cardFocusExpansion), un
          // pur effet de peinture qui déborde quand même dans l'espacement
          // du Wrap. Un espacement fixe de 12px suffisait pour les petites
          // tuiles d'autres grilles mais pas pour celles-ci, nettement plus
          // grandes (squarePosterSide) - calculé proportionnellement pour
          // toujours absorber le débordement, quelle que soit la taille.
          spacing: _libraryGridTileSpacing(squarePosterSide),
          runSpacing: _libraryGridTileSpacing(squarePosterSide),
          children: [
            for (final (i, item) in visibleItems.indexed)
              _buildLibraryGridTile(
                item,
                squarePosterSide,
                focusColor,
                cardExpansion,
                focusNode: nodes[i],
                onKeyEvent: buildKeyHandler(i),
              ),
            // 26.10, Sid ("me donner a quelque part la possibilité de
            // choisir lesquels je veux voir, les autres via un bouton
            // voir plus") - même GridButtonCard, même nav D-pad que les
            // vraies tuiles (index = visibleItems.length, juste après la
            // dernière tuile réelle). 28.10 : resté carré à la hauteur de
            // l'image 16:9 des tuiles désormais rectangulaires (pas de
            // titre dessous à aligner, un "+N" suffit dans le bouton).
            if (hasHidden)
              SizedBox(
                width: squarePosterSide,
                height: squarePosterSide * 9 / 16,
                child: GridButtonCard(
                  icon: Icons.add,
                  showIcon: true,
                  label: '$hiddenCount+',
                  width: squarePosterSide,
                  height: squarePosterSide * 9 / 16,
                  focusColor: focusColor,
                  cardFocusExpansion: cardExpansion,
                  focusNode: nodes[visibleItems.length],
                  onKeyEvent: buildKeyHandler(visibleItems.length),
                  onTap: () => _setShowAllLibraryTiles(true),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLibraryGridTile(
    AggregatedItem item,
    double squarePosterSide,
    Color focusColor,
    bool cardExpansion, {
    FocusNode? focusNode,
    KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent,
  }) {
    _fetchLibraryBackdropIfNeeded(item);
    final backdropUrl = _libraryBackdropUrls[item.id];
    // 28.10, Sid ("est ce que les vignettes peuvent être rectangulaires au
    // lieu de carrée, de la même taille que les miniatures de continuer à
    // regarder ? Et est ce que le nom de la bibliothèque peut être écrit
    // dessous et pas dedans, sur le même modèle que continuer à regarder")
    // - swapped the square GridButtonCard (icon/label overlaid on the
    // artwork) for the same MediaCard every other row already uses, at the
    // same 16:9 aspect ratio as a resume/thumb card, title below instead of
    // on top of the image. MediaCard resolves/paints imageUrl itself (its
    // own placeholder when null, same as any other media card without
    // art), so the blurred-backdrop preference this used to honour via a
    // custom background slot no longer applies here - MediaCard has no
    // equivalent hook for it.
    return MediaCard(
      title: item.name,
      imageUrl: backdropUrl,
      width: squarePosterSide,
      aspectRatio: 16 / 9,
      focusColor: focusColor,
      cardFocusExpansion: cardExpansion,
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      // 29.10, Sid ("j'ai très souvent un fond noir, parfois j'ai une
      // pochette en flou") - never wired here, on this row or the square
      // GridButtonCard it replaced, so browsing "Mes bibliothèques" (now a
      // big chunk of the home screen) never touched the shared ambient
      // backdrop - it just sat on whatever the last row that DID wire this
      // left it as, often nothing yet.
      onFocus: () => widget.onItemSelected(item),
      onHoverStart: () => widget.onItemSelected(item),
      onTap: () => _navigateToLibrary(context, item),
      onLongPress: () =>
          showContextMenu(context, item, onChanged: () => setState(() {})),
    );
  }

  Widget _buildMediaRow({
    required HomeRow row,
    required int rowIndex,
    required List<HomeRow> rows,
    required UserPreferences prefs,
    required PosterSize posterSize,
    required WatchedIndicatorBehavior watchedBehavior,
    required Color focusColor,
    required bool cardExpansion,
    required bool useSeriesThumbs,
    required AppLocalizations l10n,
  }) {
    if (row.rowType == HomeRowType.libraryTiles) {
      return _buildLibraryTilesGrid(
        row: row,
        rowIndex: rowIndex,
        rows: rows,
        posterSize: posterSize,
        focusColor: focusColor,
        cardExpansion: cardExpansion,
        l10n: l10n,
      );
    }
    final suppressFocusGlow = ThemeRegistry.active.borders.focusGlow.isNotEmpty;
    final showMediaTypeBadges = showsMediaTypeBadges(
      prefs.get(UserPreferences.mediaTypeBadgeBehavior),
      row.items,
    );
    final isSeerrRowOverride = _isSeerrFilterRow(row);
    final isRowsV2 = _isRowModern(row, prefs);
    final isModernMyMediaStatic = _isModernMyMediaStatic(row, prefs);
    final rowImageType = isSeerrRowOverride
        ? ImageType.thumb
        : (isRowsV2
            ? (isModernMyMediaStatic ? ImageType.thumb : ImageType.poster)
            : _homeRowImageTypeForRow(row, prefs));
    final desktopScale = _desktopUiScaleFactor();
    final metadataScale = desktopScale;
    final platformScale = _rowPlatformScale(row, desktopScale);
    final v2ImageHeight =
        posterSize.portraitHeight.toDouble() * platformScale * 2;
    final v2MetadataHeightBudget = _v2MetadataBudgetFor(row, prefs);
    final v2PortraitAspect = row.isAudio ? 1.0 : 2 / 3;
    final v2FocusedAspect = row.isAudio ? 1.0 : 16 / 9;
    final v2PortraitWidth = v2ImageHeight * v2PortraitAspect;
    final v2FocusedWidth = v2ImageHeight * v2FocusedAspect;
    final navbarIsTopV2 =
        widget.prefs.get(UserPreferences.navbarPosition) == NavbarPosition.top;
    final rowLeftInsetV2 =
        (navbarIsTopV2
            ? (PlatformDetection.isTV && !PlatformDetection.useMobileUi
                  ? 48.0
                  : 0.0)
            : (!PlatformDetection.useMobileUi ? 56.0 : 0.0)) +
        (!PlatformDetection.useMobileUi ? 16.0 : 0.0);
    final v2ExtendedWidth = isRowsV2
        ? (MediaQuery.of(context).size.width -
                  rowLeftInsetV2 -
                  16.0 -
                  MediaQuery.paddingOf(context).right -
                  16.0)
              .clamp(v2PortraitWidth, double.infinity)
              .toDouble()
        : v2PortraitWidth;
    // A phone caps a focused card at the row width, so the static My Media
    // card has to use the capped number or it ends up wider than any focused
    // card ever gets.
    final v2FocusedWidthForCurrentViewport =
        isRowsV2 && PlatformDetection.useMobileUi
        ? v2FocusedWidth.clamp(v2PortraitWidth, v2ExtendedWidth).toDouble()
        : v2FocusedWidth;

    double maxCardHeight = 0;
    double maxImageHeight = 0;
    double firstCardWidth = 0;
    if (isRowsV2) {
      maxImageHeight = v2ImageHeight;
      maxCardHeight = v2ImageHeight + (v2MetadataHeightBudget * metadataScale);
      firstCardWidth = isModernMyMediaStatic
          ? v2FocusedWidthForCurrentViewport
          : v2PortraitWidth;
      if (!isModernMyMediaStatic) {
        _prefetchV2RowLeadImage(
          row: row,
          rowIndex: rowIndex,
          v2ImageHeight: v2ImageHeight,
          v2FocusedWidth: v2FocusedWidth,
          useSeriesThumbs: useSeriesThumbs,
        );
      }
    } else {
      for (final item in row.items) {
        final ar = _aspectRatioForRowItem(item, row, rowImageType);
        final height =
            (ar > 1
                ? posterSize.landscapeHeight.toDouble()
                : posterSize.portraitHeight.toDouble()) *
            platformScale;
        if (height > maxImageHeight) maxImageHeight = height;
        final cardHeight = height + (_classicCardMetadataHeight * metadataScale);
        if (cardHeight > maxCardHeight) maxCardHeight = cardHeight;
        if (firstCardWidth == 0) firstCardWidth = height * ar;
      }
      maxCardHeight += _classicRowPadding(row, prefs);
    }

    if (firstCardWidth == 0) {
      final defaultAspect = row.isAudio ? 1.0 : 2 / 3;
      firstCardWidth =
          posterSize.portraitHeight.toDouble() * platformScale * defaultAspect;
    }
    if (maxCardHeight == 0) {
      maxImageHeight = posterSize.portraitHeight.toDouble() * platformScale;
      maxCardHeight =
          maxImageHeight +
          (_classicCardMetadataHeight * metadataScale);
    }

    final rowPadding = 5.0 * metadataScale;
    final topPadding =
        rowPadding + _focusHeadroom(maxImageHeight, cardExpansion);
    final lockedRowHeight = maxCardHeight + topPadding + rowPadding;

    final subtitle = _rowSubtitle(row, l10n);
    final hasSubtitle = subtitle != null && subtitle.isNotEmpty;
    final rowTotalHeight =
        lockedRowHeight + (hasSubtitle ? 18.0 : 0.0);

    if (row.isLoading && row.items.isEmpty) {
      return _buildTitledRow(
        key: _rowContainerKey(rowIndex),
        title: _localizedRowTitle(row, l10n),
        subtitle: subtitle,
        rowIndex: rowIndex,
        hasItems: false,
        height: rowTotalHeight,
        child: SkeletonHomeRow(
          cardWidth: firstCardWidth,
          imageHeight: isRowsV2
              ? v2ImageHeight
              : (posterSize.portraitHeight.toDouble() * platformScale),
          itemSpacing: _rowItemSpacing(firstCardWidth, cardExpansion),
          leadingPadding: isRowsV2 ? _kHomeRowLabelInset : 0,
          isModern: isRowsV2,
        ),
      );
    }

    return _buildTitledRow(
      key: _rowContainerKey(rowIndex),
      title: _localizedRowTitle(row, l10n),
      subtitle: subtitle,
      rowIndex: rowIndex,
      hasItems: row.items.isNotEmpty,
      height: rowTotalHeight,
      child: LockedFocusRow<AggregatedItem>(
        key: _rowKey(rowIndex),
        items: row.items,
          itemKey: _rowItemIdentity,
          hubKey: _hubKeyForRow(row),
          controller: _rowHorizontalController(rowIndex),
          height: lockedRowHeight,
          itemExtent: firstCardWidth,
          itemSpacing: _rowItemSpacing(firstCardWidth, cardExpansion),
          leadingPadding: isRowsV2 ? _kHomeRowLabelInset : 0,
          clipBehavior: (isRowsV2 || cardExpansion) ? Clip.none : Clip.hardEdge,
          padding: EdgeInsets.fromLTRB(
            _kHomeRowLabelInset,
            topPadding,
            20,
            rowPadding,
          ),
          onFocusChange: (has) => _onRowFocusTracked(rowIndex, has),
          onVerticalNavigation: (isUp) => _onRowVerticalNavigation(
            rowIndex: rowIndex,
            rows: rows,
            isUp: isUp,
          ),
          onLeftEdge: _onRowLeftEdge,
          onIndexChanged: (index, item) {
          final forceReveal = _forceRevealOnNextRowFocusFromMediaBar;
          _forceRevealOnNextRowFocusFromMediaBar = false;
          widget.onItemSelected(item);
          if (isRowsV2) {
            final previewKey = _previewKeyFor(item, rowIndex);
            final delayExpansion =
                prefs.get(UserPreferences.delayCardExpansionOnRapidScroll);
            if (delayExpansion && !PlatformDetection.useMobileUi) {
              _v2ExpansionDwellTimer?.cancel();
              _v2ExpansionDwellTimer =
                  Timer(const Duration(milliseconds: 70), () {
                if (mounted) _settledV2PreviewKey.value = previewKey;
              });
            } else {
              _settledV2PreviewKey.value = previewKey;
            }
          }
          if (isRowsV2 && !row.isAudio && !isModernMyMediaStatic) {
            _primeV2FocusedRatings(item);
            _prefetchV2FocusNeighbors(
              row: row,
              focusedIndex: index,
              v2ImageHeight: v2ImageHeight,
              v2FocusedWidth: v2FocusedWidth,
              useSeriesThumbs: useSeriesThumbs,
            );
          }
          unawaited(
            _revealAndScrollToPinnedInfo(ignoreScrollCooldown: forceReveal),
          );
          if (_suppressNextRowPreviewFromMediaBar) {
            _suppressNextRowPreviewFromMediaBar = false;
            _finishSharedPreview();
            return;
          }
          final canPreview = _supportsEpisodePreview(item);
          if (!PlatformDetection.useMobileUi && canPreview) {
            _schedulePreview(item, delay: _previewStartDelay, rowIndex: rowIndex);
          } else {
            _finishSharedPreview();
          }
          if (index >= row.items.length - 8) {
            widget.viewModel.loadMoreForRow(rowIndex);
          }
        },
        onLongPress: (_, item) =>
            showContextMenu(context, item, onChanged: () => setState(() {})),
        onTap: (_, item) {
          _finishSharedPreview(releaseResources: true);
          if (row.rowType == HomeRowType.libraryTiles) {
            _navigateToLibrary(context, item);
          } else if (row.rowType == HomeRowType.genres && row.id == 'genres') {
            context.push(Destinations.genre(item.name, genreId: item.id));
          } else if (row.rowType == HomeRowType.studios && row.id == 'studios') {
            context.push(Destinations.studio(item.name));
          } else if (item.serverId == 'seerr') {
            _navigateToSeerrItem(context, item);
          } else if (row.rowType == HomeRowType.resume ||
              row.rowType == HomeRowType.nextUp) {
            unawaited(_playDirectlyFromRow(item));
          } else {
            context.push(
              Destinations.itemOrPhoto(
                item.id,
                serverId: item.serverId,
                type: item.type,
                channelId: item.channelId,
              ),
            );
          }
        },
        itemBuilder: (ctx, item, idx, isFocused) {
          final requestScale = MediaQuery.devicePixelRatioOf(
            context,
          ).clamp(1.0, 2.0);
          final imageApi = widget.viewModel.imageApiForServer(item.serverId);
          final previewKey = _previewKeyFor(item, rowIndex);
          final isV2MobileTouch = isRowsV2 && PlatformDetection.useMobileUi;
          final delayExpansion =
              prefs.get(UserPreferences.delayCardExpansionOnRapidScroll);
          return SelectorBuilder<bool>(
            listenable: _v2ExpansionListenable,
            select: () => _effectiveV2Focused(
              previewKey: previewKey,
              isFocused: isFocused,
              isRowsV2: isRowsV2,
              isV2MobileTouch: isV2MobileTouch,
              delayExpansion: delayExpansion,
            ),
            builder: (ctx, effectiveV2Focused) {
          late final double ar;
          late final double width;
          late final String? imageUrl;

          if (isRowsV2) {
            if (isModernMyMediaStatic) {
              ar = v2FocusedAspect;
              width = v2FocusedWidthForCurrentViewport;
              imageUrl = _cachedRowImageUrl(
                item,
                imageApi,
                v2ImageHeight,
                ImageType.thumb,
                false,
                requestScale,
                isMyMediaRow: true,
              );
            } else {
              // 30.09, Sid: "j'ai toujours ce souci de Poster / Miniature de
              // l'épisode / Entrer dans la fiche" on every row beyond
              // Resume/Next Up too - same V2 "Modern" expand-on-focus swap
              // to an episode thumbnail (28.09's targeted fix only ever
              // covered resume/nextUp). Extended to every row here; only
              // Mes bibliothèques keeps its own expand behavior, via its
              // own separate isModernMyMediaStatic/modernCardsOnMyMediaRow
              // setting above.
              ar = v2PortraitAspect;
              width = v2PortraitWidth;
              imageUrl = _cachedRowImageUrl(
                item,
                imageApi,
                v2ImageHeight,
                ImageType.poster,
                item.type == 'Episode' ? true : useSeriesThumbs,
                requestScale,
                isMyMediaRow: row.rowType == HomeRowType.libraryTiles,
              );
            }
          } else {
            final image = _unfocusedCardImage(
              row,
              item,
              prefs: prefs,
              posterSize: posterSize,
              useSeriesThumbs: useSeriesThumbs,
              requestScale: requestScale,
            );
            ar = image.aspectRatio;
            width = image.width;
            imageUrl = image.url;
          }

          final canPreview = _supportsEpisodePreview(item);

          return ValueListenableBuilder<String?>(
            valueListenable: _activePreviewKeyNotifier,
            builder: (context, activePreviewKey, _) {
              return ValueListenableBuilder<bool>(
                valueListenable: _previewReadyNotifier,
                builder: (context, previewReady, _) {
                  final showPreviewVideo = activePreviewKey == previewKey && previewReady;

                  void navigateToItem() {
                    if (row.rowType == HomeRowType.libraryTiles) {
                      _navigateToLibrary(context, item);
                    } else if (row.rowType == HomeRowType.genres && row.id == 'genres') {
                      context.push(Destinations.genre(item.name, genreId: item.id));
                    } else if (item.serverId == 'seerr') {
                      _navigateToSeerrItem(context, item);
                    } else if (row.rowType == HomeRowType.resume ||
                        row.rowType == HomeRowType.nextUp) {
                      // 03.10: le onTap partagé plus haut (avec cette même
                      // branche) n'est câblé QUE sur la touche "select"
                      // télécommande/clavier (LockedFocusRow._onKeyEvent) -
                      // jamais sur le tap tactile, qui passe par le onTap
                      // propre de MediaCard et appelle navigateToItem()
                      // directement. D'où le bug : lecture directe marchait
                      // en théorie mais jamais au doigt sur mobile.
                      unawaited(_playDirectlyFromRow(item));
                    } else {
                      context.push(
                        Destinations.itemOrPhoto(
                          item.id,
                          serverId: item.serverId,
                          type: item.type,
                          channelId: item.channelId,
                        ),
                      );
                    }
                  }

                  final String cardTitle;
                  final String? cardSubtitle;
                  final Widget? cardSubtitleWidget;

          if (item.type == 'Episode') {
            final s = item.parentIndexNumber;
            final e = item.indexNumber;
            final episodeInfo = switch ((s, e)) {
              (final season?, final episode?) => 'S$season:E$episode',
              _ => null,
            };
            cardTitle = item.seriesName ?? item.name;
            if (isRowsV2 && effectiveV2Focused) {
              cardSubtitle = null;
              final row2Text = episodeInfo != null
                  ? '$episodeInfo - ${item.name}'
                  : item.name;
              final row3Text = _v2MetadataLine(item);
              final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
              final baseTextStyle =
                  Theme.of(context).textTheme.bodySmall ??
                  const TextStyle(fontSize: 12);
              final subtitleColor = isNeon
                  ? AppColorScheme.onSurface
                  : Theme.of(context).colorScheme.onSurface.withAlpha(180);
              final subtitleStyle = baseTextStyle.copyWith(
                color: subtitleColor,
                shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
              );

              cardSubtitleWidget = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    row2Text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subtitleStyle,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    row3Text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subtitleStyle,
                  ),
                ],
              );
            } else if (isRowsV2) {
              cardSubtitle = episodeInfo ?? item.name;
              cardSubtitleWidget = null;
            } else {
              // Classic cards never expand, so their one subtitle line carries
              // the episode name alongside the numbers.
              cardSubtitle = episodeInfo != null
                  ? '$episodeInfo - ${item.name}'
                  : item.name;
              cardSubtitleWidget = null;
            }
          } else if (isRowsV2 && item.type == 'Season') {
            cardTitle = item.seriesName ?? item.name;
            cardSubtitle = item.name;
            cardSubtitleWidget = null;
          } else {
            cardTitle = item.name;
            final showUserRatings = item.rawData['ShowUserRatings'] == true;
            final userRating = item.rawData['UserRating'] as String? ?? '';
            if (showUserRatings && userRating.isNotEmpty) {
              cardSubtitle = userRating;
            } else {
              // 30.09: was gated on canUseExpandedV2Card (now removed, see
              // above) - the expanded-card metadata line never shows since
              // no row still expands on focus outside Mes bibliothèques.
              cardSubtitle = item.subtitle;
            }
            cardSubtitleWidget = null;
          }

                  // Seerr genre cards print their name across the artwork,
                  // the way the Jellyfin genre row does.
                  final isSeerrGenreCard =
                      _isSeerrFilterRow(row) && item.type == 'Genre';
                  // Flagged by appendForgottenViewingFronts(): an earlier,
                  // still-unwatched run of episodes NextUp lost track of
                  // because a later episode was watched first.
                  final isForgottenFront =
                      item.rawData['_isForgottenFront'] == true;
                  final card = MediaCard(
                    animeMarkerItemId: isSeerrGenreCard ? null : item.id,
                    title: cardTitle,
                    imageOverlays: [
                      if (isSeerrGenreCard)
                        Positioned.fill(child: SeerrGenreLabel(name: item.name))
                      else if (isForgottenFront)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Tooltip(
                            message: 'Reprise oubliée',
                            child: const MediaForgottenFrontBadge(size: 22),
                          ),
                        ),
                    ],
                    subtitle: cardSubtitle,
                    subtitleWidget: cardSubtitleWidget,
                    imageUrl: imageUrl,
                    width: width,
                    aspectRatio: ar,
                    // Safe to compare doubles here, since ar is assigned
                    // this same constant and audio and Seerr filter rows
                    // already get a different ratio.
                    isBanner: ar == kBannerAspectRatio,
                    isFavorite: item.isFavorite,
                    isPlayed: item.isPlayed,
                    itemId: item.id,
                    unplayedCount: item.unplayedItemCount,
                    playedPercentage: item.playedPercentage,
                    watchedBehavior: watchedBehavior,
                    itemType: item.type,
                    seerrMediaType: showMediaTypeBadges ? item.seerrMediaType : null,
                    seerrStatus: item.seerrStatus,
                    isGenreFallback: (row.rowType == HomeRowType.genres && row.id == 'genres') &&
                        (() {
                          final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
                          return primaryAr == null || primaryAr >= 1.0;
                        })(),
                    focusColor: (row.rowType == HomeRowType.genres && row.id == 'genres')
                        ? ThemeRegistry.active.borders.focusBorder.color
                        : focusColor,
                    cardFocusExpansion: _isHomeRowsStyleV2() ? false : cardExpansion && !showPreviewVideo,
                    externalIsFocused: effectiveV2Focused,
                    suppressImageFocusBorder: showPreviewVideo,
                    suppressFocusGlow: suppressFocusGlow,
                    onHoverStart: () {
                      unawaited(
                        _revealAndScrollToPinnedInfo(fromMouseHover: true),
                      );
                      widget.onItemSelected(item);
                      if (isRowsV2) {
                        _mouseHoveredV2Key.value = previewKey;
                        if (!row.isAudio) {
                          _primeV2FocusedRatings(item);
                        }
                      }
                      if (!PlatformDetection.useMobileUi && canPreview) {
                        _schedulePreview(item, delay: _previewStartDelay, rowIndex: rowIndex);
                      } else {
                        _finishSharedPreview();
                      }
                    },
                    onHoverEnd: () {
                      if (isRowsV2) {
                        if (_mouseHoveredV2Key.value == previewKey) {
                          _mouseHoveredV2Key.value = null;
                        }
                        _finishSharedPreview();
                      } else {
                        _stopPreviewFor(item, rowIndex);
                      }
                    },
                    onLongPress: () => showContextMenu(
                      context,
                      item,
                      onChanged: () => setState(() {}),
                    ),
                    onTap: () {
                      if (isV2MobileTouch) {
                        if (_mobilePressedV2Key.value == previewKey) {
                          _mobilePressedV2Key.value = null;
                          _finishSharedPreview(releaseResources: true);
                          navigateToItem();
                        } else {
                          _mobilePressedV2Key.value = previewKey;
                          _mouseHoveredV2Key.value = null;
                          widget.onItemSelected(item);
                          _primeV2FocusedRatings(item);
                        }
                        return;
                      }

                      if (isRowsV2) {
                        _mobilePressedV2Key.value = null;
                        _mouseHoveredV2Key.value = null;
                      }
                      _finishSharedPreview(releaseResources: true);
                      navigateToItem();
                    },
                  );

                  final previewWrappedCard = !canPreview
                      ? card
                      : _PreviewCardShell(
                          card: card,
                          width: width,
                          aspectRatio: ar,
                          showVideo: showPreviewVideo,
                          useMedia3: showPreviewVideo && _previewUsingMedia3,
                          controller: _previewController,
                          appleTvTextureId: showPreviewVideo && _previewUsingAppleTv
                              ? _appleTvPreviewPlayer?.textureId
                              : null,
                          isFocused: isFocused,
                          focusColor: focusColor,
                        );

                  if (isRowsV2) {
                    final showExtendedSection = effectiveV2Focused;
                    final extendedSection = showExtendedSection
                        ? _buildV2ExtendedSection(
                            ctx,
                            item,
                            // Ratings are cached under the global item key, so
                            // look them up without the row index.
                            _previewKeyFor(item),
                            cardWidth: width,
                            extendedWidth: v2ExtendedWidth,
                            isAudioRow: row.isAudio,
                          )
                        : null;
                    final modernSpeed =
                        prefs.get(UserPreferences.modernCardTransitionSpeed);
                    return AnimatedSize(
                      duration: modernSpeed.duration,
                      curve: Curves.easeInOutCubic,
                      alignment: Alignment.topLeft,
                      clipBehavior: Clip.none,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          previewWrappedCard,
                          if (extendedSection != null) ...[
                            const SizedBox(height: 4),
                            extendedSection,
                          ],
                        ],
                      ),
                    );
                  }

                  return previewWrappedCard;
                },
              );
            },
          );
            },
          );
        },
      ),
    );
  }

  Widget _buildV2ExtendedSection(
    BuildContext context,
    AggregatedItem item,
    String itemKey, {
    required double cardWidth,
    required double extendedWidth,
    required bool isAudioRow,
  }) {
    return ValueListenableBuilder<Map<String, Map<String, double>>>(
      valueListenable: _v2AdditionalRatingsNotifier,
      builder: (context, ratingsByKey, _) {
        final additionalRatings = ratingsByKey[itemKey] ?? {};
        final hasAnyRating = item.communityRating != null ||
            item.criticRating != null ||
            additionalRatings.isNotEmpty;
        final overview = isAudioRow ? '' : (item.overview ?? '');
        if (!hasAnyRating && overview.isEmpty) {
          return SizedBox(width: cardWidth);
        }

    final isNeon = ThemeRegistry.active.id == ThemeRegistry.neonPulseId;
    final baseStyle =
        Theme.of(context).textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    final overviewStyle = baseStyle.copyWith(
      color: isNeon
          ? AppColorScheme.onSurface
          : Theme.of(context).colorScheme.onSurface.withAlpha(180),
      shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
      height: 1.4,
    );

        return SizedBox(
          width: cardWidth,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topLeft,
            children: [
              SizedBox(
                width: extendedWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasAnyRating)
                      RatingsRow(
                        ratings: additionalRatings,
                        communityRating: item.communityRating,
                        criticRating: item.criticRating,
                        personalRating: item.personalRating,
                        enableAdditionalRatings: widget.prefs.get(
                          UserPreferences.enableAdditionalRatings,
                        ),
                        enabledRatings: widget.prefs.get(
                          UserPreferences.enabledRatings,
                        ),
                        showLabels: widget.prefs.get(
                          UserPreferences.showRatingLabels,
                        ),
                        showBadges: widget.prefs.get(
                          UserPreferences.showRatingBadges,
                        ),
                      ),
                    if (overview.isNotEmpty && !widget.prefs.get(UserPreferences.hideHomeMediaDescription))
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          cleanOverview(overview),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: overviewStyle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _v2MetadataLine(AggregatedItem item) {
    final parts = <String>[];
    if (item.type == 'MusicAlbum' || item.type == 'Audio') {
      final artist = (item.albumArtist ?? '').trim().isNotEmpty
          ? item.albumArtist!.trim()
          : (item.albumArtists.isNotEmpty
              ? (item.albumArtists.first['Name'] as String?)?.trim()
              : (item.artists.isNotEmpty ? item.artists.first.trim() : ''));
      final year = item.productionYear;
      if (artist != null && artist.isNotEmpty) {
        if (year != null) {
          parts.add('$artist ($year)');
        } else {
          parts.add(artist);
        }
      } else if (year != null) {
        parts.add('$year');
      }
    } else {
      final year = item.productionYear;
      if (year != null) {
        parts.add('$year');
      }
    }
    final genreLabel = item.genres.take(2).join(' • ');
    if (genreLabel.isNotEmpty) {
      parts.add(genreLabel);
    }

    final runtimeLabel = _formatRuntime(item.runtime);
    if (runtimeLabel.isNotEmpty) {
      parts.add(runtimeLabel);
    }

    return parts.join(' • ');
  }

  static String _formatRuntime(Duration? runtime) {
    if (runtime == null || runtime <= Duration.zero) {
      return '';
    }

    final totalMinutes = runtime.inMinutes;
    if (totalMinutes <= 0) {
      return '';
    }

    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours <= 0) {
      return '${minutes}m';
    }
    if (minutes == 0) {
      return '${hours}h';
    }
    return '${hours}h ${minutes}m';
  }

  Widget _buildTitledRow({
    Key? key,
    required String title,
    String? subtitle,
    required int rowIndex,
    required bool hasItems,
    required double height,
    required Widget child,
    Widget? trailing,
  }) {
    final isRowsV2 = _isHomeRowsStyleV2();
    final showHeaderControls =
        hasItems && PlatformDetection.useDesktopUi && !PlatformDetection.isTV;
    return RepaintBoundary(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        clipBehavior: Clip.none,
        child: Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              _kHomeRowLabelInset,
              isRowsV2 ? 6 : 16,
              8,
              isRowsV2 ? 1 : 8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: AppColorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColorScheme.onSurface.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (showHeaderControls) ...[
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    descendantsAreFocusable: false,
                    child: IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _scrollHomeRowHorizontal(rowIndex, -480),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    descendantsAreFocusable: false,
                    child: IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _scrollHomeRowHorizontal(rowIndex, 480),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
                ?trailing,
              ],
            ),
          ),
          child,
        ],
      ),
      ),
    );
  }

  static bool _isSeerrFilterRow(HomeRow row) =>
      row.id == 'seerr_shortcuts' ||
      row.id == 'seerr_movie_genres' ||
      row.id == 'seerr_series_genres' ||
      row.id == 'seerr_studios' ||
      row.id == 'seerr_networks';

  /// Rows whose artwork is a wide logo rather than cover art. The modern style
  /// draws every card portrait, which crops those, so these rows stay on the
  /// classic layout whichever style is picked.
  static bool _isWideArtworkRow(HomeRow row) =>
      _isSeerrFilterRow(row) ||
      (row.rowType == HomeRowType.studios && row.id == 'studios');

  static bool _isRowModern(HomeRow row, UserPreferences prefs) {
    if (prefs.get(UserPreferences.homeRowsStyle) != HomeRowsStyle.v2) {
      return false;
    }
    if (_isWideArtworkRow(row)) {
      return false;
    }
    return true;
  }

  static bool _isModernMyMediaStatic(HomeRow row, UserPreferences prefs) {
    return _isRowModern(row, prefs) &&
        (row.rowType == HomeRowType.libraryTiles ||
            row.rowType == HomeRowType.libraryTilesSmall) &&
        !prefs.get(UserPreferences.modernCardsOnMyMediaRow);
  }

  static String? _seerrTmdbImageUrl(String? path, int width) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http')) return path;
    return 'https://image.tmdb.org/t/p/w$width$path';
  }

  static void _navigateToSeerrItem(BuildContext context, AggregatedItem item) {
    final shortcut = SeerrShortcut.fromName(
      item.rawData['SeerrShortcut'] as String?,
    );
    if (shortcut != null) {
      shortcut.open(context);
      return;
    }
    final filterType = item.rawData['FilterType'] as String?;
    if (filterType != null) {
      final mediaType = item.rawData['MediaType'] as String? ?? 'movie';
      final filterName = item.rawData['FilterName'] as String? ?? item.name;
      final uri = Uri(
        path: Destinations.seerrBrowse,
        queryParameters: {
          'filterId': item.id,
          'filterName': filterName,
          'mediaType': mediaType,
          'filterType': filterType,
        },
      );
      context.push(uri.toString());
    } else {
      final mediaType = item.type == 'Series' || item.type == 'tv'
          ? 'tv'
          : 'movie';
      // External rows key their items by IMDb id where they have one, which
      // Seerr can only resolve by searching, and a search can land on the
      // wrong title. The TMDB id these items also carry names exactly one.
      final tmdbId = item.tmdbId;
      context.push(
        Destinations.seerrMedia(
          tmdbId != null && tmdbId.isNotEmpty ? tmdbId : item.id,
          mediaType: mediaType,
          title: item.name,
        ),
      );
    }
  }

  static void _navigateToLibrary(BuildContext context, AggregatedItem item) {
    // Game libraries route to the EmulatorJS browser, everything else by its
    // collection type. Shared with the sidebar, toolbar and bottom nav.
    context.push(libraryRoute(
      item.id,
      item.rawData['CollectionType'] as String?,
      item.name,
      serverId: item.serverId,
    ));
  }

  static String? _resolveImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    bool useSeriesThumbs,
    double requestScale,
  ) {
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    if (useSeriesThumbs && item.type == 'Episode') {
      final sId = item.seriesId ?? item.parentPrimaryImageItemId;
      final sTag = item.seriesPrimaryImageTag ?? item.parentPrimaryImageTag;
      if (sId != null) {
        return imageApi.getPrimaryImageUrl(sId, maxHeight: maxH, tag: sTag);
      }
    }
    return _resolvePrimaryImageUrl(item, imageApi, maxHeight: maxH);
  }

  static String? _resolvePrimaryImageUrl(
    AggregatedItem item,
    ImageApi imageApi, {
    int? maxHeight,
    int? maxWidth,
  }) {
    String? primary(String? id, String? tag) {
      if (id == null || tag == null) return null;
      return imageApi.getPrimaryImageUrl(
        id,
        maxHeight: maxHeight,
        maxWidth: maxWidth,
        tag: tag,
      );
    }

    if (item.type == 'Genre' || item.type == 'MusicGenre') {
      final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
      if (primaryAr == null || primaryAr >= 1.0) {
        final repUrl = primary(item.primaryImageItemId, item.primaryImageTagField);
        if (repUrl != null) return repUrl;
      }
    }

    return primary(item.id, item.primaryImageTag) ??
        primary(item.primaryImageItemId, item.primaryImageTagField) ??
        primary(item.parentPrimaryImageItemId, item.parentPrimaryImageTag);
  }

  static String? _resolveLandscapeImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    double requestScale,
  ) {
    final maxW = artworkRequestWidth(
      height * 16 / 9,
      requestScale,
      ArtworkShape.landscape,
    );
    if (item.backdropImageTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        item.id,
        maxWidth: maxW,
        tag: item.backdropImageTags.first,
      );
    }
    if (item.type != 'Video' && item.type != 'MusicVideo') {
      final parentId = item.parentBackdropItemId;
      final parentTags = item.parentBackdropImageTags;
      if (parentId != null && parentTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentId,
          maxWidth: maxW,
          tag: parentTags.first,
        );
      }
    }
    return _resolvePrimaryImageUrl(item, imageApi, maxWidth: maxW);
  }

  /// Whether a stored path already points at artwork. External rows hold either
  /// a TMDB path or a full URL, and both mean there is nothing to look up.
  static bool _hasSeerrBackdrop(String? path) =>
      path != null && (path.startsWith('/') || path.startsWith('http'));

  void _fetchBackdropIfNeeded(AggregatedItem item) async {
    if (item.serverId != 'seerr') return;
    if (_hasSeerrBackdrop(item.rawData['BackdropPath'] as String?)) return;
    if (_dynamicBackdrops.containsKey(item.id)) return;
    if (!_fetchingBackdrops.add(item.id)) return;

    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();

      final title = item.rawData['Name'] as String?;
      final searchPage = await repo.search(title != null && title.isNotEmpty ? title : item.id);
      if (searchPage.results.isNotEmpty) {
        final year = item.rawData['ProductionYear'] as int?;
        var matchedItem = searchPage.results.first;
        if (year != null) {
          for (final result in searchPage.results) {
            final resultYearStr = result.releaseDate ?? result.firstAirDate;
            if (resultYearStr != null && resultYearStr.length >= 4) {
              final resultYear = int.tryParse(resultYearStr.substring(0, 4));
              if (resultYear == year) {
                matchedItem = result;
                break;
              }
            }
          }
        }
        if (matchedItem.backdropPath != null && matchedItem.backdropPath!.isNotEmpty) {
          if (mounted) {
            setState(() {
              _dynamicBackdrops[item.id] = matchedItem.backdropPath!;
            });
          }
        }
      }
    } catch (e) {
      debugPrint('[HomeScreen] Failed to fetch backdrop for ${item.id}: $e');
    } finally {
      _fetchingBackdrops.remove(item.id);
    }
  }

  /// Collection types worth querying for a representative backdrop - a
  /// playlist, box set, or Live TV "library" tile has no meaningful single
  /// cover to borrow, so those are left plain rather than spending a
  /// request that would come back empty or misleading.
  static const _libraryBackdropEligibleCollectionTypes = {
    'movies',
    'tvshows',
    'music',
    'musicvideos',
    'books',
    'homevideos',
    '',
  };

  void _fetchLibraryBackdropIfNeeded(AggregatedItem library) async {
    final collectionType =
        (library.rawData['CollectionType'] as String? ?? '').toLowerCase();
    if (!_libraryBackdropEligibleCollectionTypes.contains(collectionType)) {
      return;
    }
    if (_libraryBackdropUrls.containsKey(library.id)) return;
    if (!_fetchingLibraryBackdrops.add(library.id)) return;

    try {
      final client = _clientForItem(library);
      if (client == null) return;
      final response = await client.itemsApi.getItems(
        parentId: library.id,
        recursive: true,
        limit: 1,
        sortBy: 'Random',
        filters: const ['IsNotFolder'],
        fields: 'PrimaryImageAspectRatio',
      );
      final items = (response['Items'] as List?)
          ?.cast<Map<String, dynamic>>();
      if (items == null || items.isEmpty) return;
      final found = items.first;
      final foundId = found['Id']?.toString();
      final tag = (found['ImageTags'] as Map?)?['Primary'] as String?;
      if (foundId == null || tag == null) return;
      final url = client.imageApi.getPrimaryImageUrl(
        foundId,
        maxWidth: 400,
        tag: tag,
      );
      if (mounted) {
        setState(() => _libraryBackdropUrls[library.id] = url);
      }
    } catch (e) {
      debugPrint(
        '[HomeScreen] Failed to fetch library backdrop for ${library.id}: $e',
      );
    } finally {
      _fetchingLibraryBackdrops.remove(library.id);
    }
  }

  String? _resolveV2FocusedImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    bool useSeriesThumbs,
    double requestScale, {
    bool isPrefetch = false,
  }) {
    if (item.type == 'Genre' || item.type == 'MusicGenre') {
      final parentBackdropItemId = item.parentBackdropItemId;
      final parentBackdropTags = item.parentBackdropImageTags;
      final maxW = artworkRequestWidth(
        height * 16 / 9,
        requestScale,
        ArtworkShape.landscape,
      );
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
    }

    if (item.serverId == 'seerr') {
      if (!isPrefetch) {
        _fetchBackdropIfNeeded(item);
      }
      final dynamicBackdrop = _dynamicBackdrops[item.id];
      if (dynamicBackdrop != null) {
        return _seerrTmdbImageUrl(dynamicBackdrop, 1280);
      }
      final backdrop = item.rawData['BackdropPath'] as String?;
      if (_hasSeerrBackdrop(backdrop)) {
        return _seerrTmdbImageUrl(backdrop, 1280);
      }
      return _seerrTmdbImageUrl(item.rawData['PosterPath'] as String?, 300);
    }
    final maxW = artworkRequestWidth(
      height * 16 / 9,
      requestScale,
      ArtworkShape.landscape,
    );
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    if (!useSeriesThumbs) {
      if (item.type == 'Episode') {
        final episodePrimary = _resolvePrimaryImageUrl(
          item,
          imageApi,
          maxHeight: maxH,
          maxWidth: maxW,
        );
        if (episodePrimary != null) {
          return episodePrimary;
        }
      }
    }
    final itemThumbTag = _tagForType(item, 'Thumb');
    if (itemThumbTag != null) {
      return imageApi.getThumbImageUrl(
        item.id,
        maxWidth: maxW,
        tag: itemThumbTag,
      );
    }

    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;
    if (parentThumbItemId != null && parentThumbTag != null) {
      return imageApi.getThumbImageUrl(
        parentThumbItemId,
        maxWidth: maxW,
        tag: parentThumbTag,
      );
    }

    if (item.backdropImageTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        item.id,
        maxWidth: maxW,
        tag: item.backdropImageTags.first,
      );
    }

    final parentBackdropItemId = item.parentBackdropItemId;
    final parentBackdropTags = item.parentBackdropImageTags;
    if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
      return imageApi.getBackdropImageUrl(
        parentBackdropItemId,
        maxWidth: maxW,
        tag: parentBackdropTags.first,
      );
    }

    return _resolvePrimaryImageUrl(
      item,
      imageApi,
      maxHeight: maxH,
      maxWidth: maxW,
    );
  }

  static ImageType _homeRowImageTypeForRow(HomeRow row, UserPreferences prefs) {
    if (row.isAudio) {
      return ImageType.poster;
    }
    if (_isSeerrFilterRow(row)) {
      return ImageType.thumb;
    }
    if (row.rowType == HomeRowType.latestMedia && _isLatestMusicRow(row)) {
      return ImageType.poster;
    }

    if (prefs.get(UserPreferences.homeRowsUniversalOverride)) {
      return prefs.get(UserPreferences.homeRowsUniversalImageType);
    }

    final sectionType = _sectionTypeForRow(row, prefs);
    if (sectionType == null) {
      return ImageType.poster;
    }
    return prefs.get(UserPreferences.homeRowImageType(sectionType));
  }

  static HomeSectionType? _sectionTypeForRow(HomeRow row, UserPreferences prefs) {
    final config = prefs.homeSectionsConfig.firstWhereOrNull((c) => c.stableId == row.id);
    if (config != null) {
      return config.type;
    }

    return switch (row.rowType) {
      HomeRowType.resume => HomeSectionType.resume,
      HomeRowType.nextUp => HomeSectionType.nextUp,
      HomeRowType.latestMedia => HomeSectionType.latestMedia,
      HomeRowType.favorites => switch (row.id) {
        'favorites_movies' => HomeSectionType.favoriteMovies,
        'favorites_series' => HomeSectionType.favoriteSeries,
        'favorites_episodes' => HomeSectionType.favoriteEpisodes,
        'favorites_people' => HomeSectionType.favoritePeople,
        'favorites_artists' => HomeSectionType.favoriteArtists,
        'favorites_musicvideos' => HomeSectionType.favoriteMusicVideos,
        'favorites_albums' => HomeSectionType.favoriteAlbums,
        'favorites_songs' => HomeSectionType.favoriteSongs,
        _ => HomeSectionType.latestMedia,
      },
      HomeRowType.collections => HomeSectionType.collections,
      HomeRowType.genres => HomeSectionType.genres,
      HomeRowType.studios => HomeSectionType.studios,
      HomeRowType.libraryTiles => HomeSectionType.libraryTilesSmall,
      HomeRowType.playlists => HomeSectionType.playlists,
      HomeRowType.liveTv => HomeSectionType.liveTv,
      HomeRowType.activeRecordings => HomeSectionType.activeRecordings,
      HomeRowType.recentlyReleased => HomeSectionType.recentlyReleased,
      _ => null,
    };
  }

  static bool _isLatestMusicRow(HomeRow row) {
    if (row.rowType != HomeRowType.latestMedia || row.items.isEmpty) {
      return false;
    }
    return row.items.every(
      (item) =>
          item.type == 'Audio' ||
          item.type == 'MusicAlbum' ||
          item.type == 'MusicArtist',
    );
  }

  /// The image an unfocused card in [row] paints for [item], with the width
  /// it paints it at. The item builder and the row prefetch both read this,
  /// so the prefetch always warms the entry the card looks up.
  ({String? url, double width, double aspectRatio}) _unfocusedCardImage(
    HomeRow row,
    AggregatedItem item, {
    required UserPreferences prefs,
    required PosterSize posterSize,
    required bool useSeriesThumbs,
    required double requestScale,
  }) {
    final imageApi = widget.viewModel.imageApiForServer(item.serverId);
    final isRowsV2 = _isRowModern(row, prefs);
    final isModernMyMediaStatic = _isModernMyMediaStatic(row, prefs);
    final rowImageType = _isSeerrFilterRow(row)
        ? ImageType.thumb
        : (isRowsV2
              ? (isModernMyMediaStatic ? ImageType.thumb : ImageType.poster)
              : _homeRowImageTypeForRow(row, prefs));
    final platformScale = _rowPlatformScale(row, _desktopUiScaleFactor());
    final isMyMediaRow = row.rowType == HomeRowType.libraryTiles;
    if (isRowsV2 && !isModernMyMediaStatic) {
      final v2ImageHeight =
          posterSize.portraitHeight.toDouble() * platformScale * 2;
      final aspect = row.isAudio ? 1.0 : 2 / 3;
      final url = _cachedRowImageUrl(
        item,
        imageApi,
        v2ImageHeight,
        ImageType.poster,
        item.type == 'Episode' ? true : useSeriesThumbs,
        requestScale,
        isMyMediaRow: isMyMediaRow,
      );
      return (url: url, width: v2ImageHeight * aspect, aspectRatio: aspect);
    }
    final ar = _aspectRatioForRowItem(item, row, rowImageType);
    final height =
        (ar > 1
            ? posterSize.landscapeHeight.toDouble()
            : posterSize.portraitHeight.toDouble()) *
        platformScale;
    final url = _cachedRowImageUrl(
      item,
      imageApi,
      height,
      rowImageType,
      useSeriesThumbs,
      requestScale,
      isMyMediaRow: isMyMediaRow,
    );
    return (url: url, width: height * ar, aspectRatio: ar);
  }

  void _scheduleRowPrefetch() {
    if (!mounted || _isBackgrounded) return;
    _rowPrefetchDebounce?.cancel();
    _rowPrefetchDebounce = Timer(_rowPrefetchDelay, _runRowPrefetch);
  }

  void _runRowPrefetch() {
    _rowPrefetchDebounce = null;
    if (!mounted) return;
    final prefs = widget.prefs;
    final connectivity = GetIt.instance.isRegistered<ConnectivityService>()
        ? GetIt.instance<ConnectivityService>()
        : null;
    final budget = rowPrefetchBudget(
      tier: prefs.resolveDevicePerformanceTier(),
      canReachServer: connectivity?.canReachServer ?? true,
      isBackgrounded: _isBackgrounded,
      cellularOnly: connectivity?.isCellularOnly ?? false,
    );
    if (budget == null) return;

    final rows = widget.viewModel.rows;
    if (rows.isEmpty) return;
    final posterSize =
        (_isHomeRowsStyleV2() &&
            !prefs.containsPreference(UserPreferences.posterSize))
        ? PosterSize.small
        : prefs.get(UserPreferences.posterSize);
    final useSeriesThumbs = prefs.get(UserPreferences.seriesThumbnailsEnabled);
    final requestScale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final viewportWidth = MediaQuery.sizeOf(context).width;

    bool isMediaRow(HomeRow row) =>
        !row.isLoading &&
        row.items.isNotEmpty &&
        row.rowType != HomeRowType.liveTv &&
        row.rowType != HomeRowType.libraryTilesSmall;

    ({String? url, double width, double aspectRatio}) imageOf(
      HomeRow row,
      AggregatedItem item,
    ) => _unfocusedCardImage(
      row,
      item,
      prefs: prefs,
      posterSize: posterSize,
      useSeriesThumbs: useSeriesThumbs,
      requestScale: requestScale,
    );

    final targets = homeRowPrefetchTargets(
      rowCount: rows.length,
      fromRow: _activeFocusedRowIndex ?? 0,
      rowsAhead: budget.rowsAhead,
      visibleCards: (index) => visibleCardsFor(
        viewportWidth: viewportWidth,
        cardWidth: imageOf(rows[index], rows[index].items.first).width,
        spacing: _rowPrefetchCardSpacing,
      ),
      extraCards: budget.extraCards,
      isRowReady: (index) => isMediaRow(rows[index]),
      itemCount: (index) => rows[index].items.length,
    );
    if (_rowPrefetchedUrls.length > 800) _rowPrefetchedUrls.clear();

    for (final target in targets) {
      final row = rows[target.row];
      for (final item in row.items.take(target.count)) {
        final image = imageOf(row, item);
        final url = image.url;
        if (url == null || !_rowPrefetchedUrls.add(url)) continue;
        if (_rowPrefetchInFlight >= _rowPrefetchMaxInFlight) return;
        _rowPrefetchInFlight++;
        unawaited(
          ArtworkDecode.precache(
            context,
            url,
            layoutWidth: image.width,
            maxWidth: MediaCard.decodeMaxWidthFor(image.aspectRatio),
            priority: ImageFetchPriority.low,
          ).whenComplete(() => _rowPrefetchInFlight--).catchError((_) {
            _rowPrefetchedUrls.remove(url);
          }),
        );
      }
    }
  }

  /// What keeps a card's element across a page append. Server and id
  /// together, since a multi-server home can list the same id twice.
  static Object _rowItemIdentity(AggregatedItem item, int index) =>
      '${item.serverId}|${item.id}';

  static double _aspectRatioForRowItem(
    AggregatedItem item,
    HomeRow row,
    ImageType imageType,
  ) {
    if (row.isAudio) {
      return 1.0;
    }
    if (row.rowType == HomeRowType.liveTvFavorites) {
      return 1.0;
    }
    if (_isSeerrFilterRow(row)) {
      return 16 / 9;
    }
    double thumbAspectRatio() {
      return switch (item.type) {
        'MusicAlbum' || 'MusicArtist' || 'Audio' || 'Playlist' || 'Person' => 1,
        _ => 16 / 9,
      };
    }

    return switch (imageType) {
      ImageType.thumb => thumbAspectRatio(),
      ImageType.banner => kBannerAspectRatio,
      ImageType.poster => switch (item.type) {
        'MusicAlbum' ||
        'MusicArtist' ||
        'Audio' ||
        'Playlist' ||
        'Person' => 1.0,
        'Studio' || 'Network' => 16 / 9,
        _ => 2 / 3,
      },
    };
  }

  static String? _resolveRowImageUrl(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    bool useSeriesThumbs,
    double requestScale, {
    bool isMyMediaRow = false,
  }) {
    if (imageType == ImageType.poster && isMyMediaRow) {
      final primaryAr = item.rawData['PrimaryImageAspectRatio'] as num?;
      if (primaryAr != null && primaryAr >= 1.0) {
        return null;
      }
    }

    if (item.type == 'Studio' || item.type == 'Network') {
      final primaryUrl = _resolvePrimaryImageUrl(
        item,
        imageApi,
        maxHeight: artworkRequestWidth(
          height,
          requestScale,
          ArtworkShape.poster,
        ),
        maxWidth: artworkRequestWidth(
          height * 16 / 9,
          requestScale,
          ArtworkShape.landscape,
        ),
      );
      if (primaryUrl != null) return primaryUrl;
    }

    if (item.serverId == 'seerr') {
      final backdrop = _seerrTmdbImageUrl(
        item.rawData['BackdropPath'] as String?,
        1280,
      );
      final poster = _seerrTmdbImageUrl(
        item.rawData['PosterPath'] as String?,
        300,
      );
      if (imageType == ImageType.thumb || imageType == ImageType.banner) {
        return backdrop ?? poster;
      }
      return poster ?? backdrop;
    }

    if (Destinations.isLiveTvChannelType(item.type)) {
      final logoTag = item.logoImageTag;
      if (logoTag != null) {
        return imageApi.getLogoImageUrl(
          item.id,
          maxWidth: artworkRequestWidth(
            height,
            requestScale,
            ArtworkShape.poster,
          ),
          tag: logoTag,
        );
      }
    }

    final itemThumbTag = _tagForType(item, 'Thumb');
    final itemBannerTag = _tagForType(item, 'Banner');
    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;

    // Episodes have no poster of their own, so a poster row falls back to the
    // series poster even when the series-thumb preference is off.
    if (item.type == 'Episode' &&
        (useSeriesThumbs || imageType == ImageType.poster)) {
      final seriesImage = _resolveSeriesImageForRowType(
        item,
        imageApi,
        height,
        imageType,
        requestScale,
      );
      if (seriesImage != null) {
        return seriesImage;
      }
    }

    if (imageType == ImageType.banner) {
      // Ask for the banner ratio. At 16/9 the artwork comes back about three
      // times too narrow for the card and has to be upscaled.
      final maxW = artworkRequestWidth(
        height * kBannerAspectRatio,
        requestScale,
        ArtworkShape.landscape,
      );
      if (isMyMediaRow) {
        final myMediaPrimary = _resolvePrimaryImageUrl(
          item,
          imageApi,
          maxWidth: maxW,
        );
        if (myMediaPrimary != null) {
          return myMediaPrimary;
        }
      }
      if (itemBannerTag != null) {
        return imageApi.getBannerImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemBannerTag,
        );
      }
      if (itemThumbTag != null) {
        return imageApi.getThumbImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemThumbTag,
        );
      }
      if (item.backdropImageTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          item.id,
          maxWidth: maxW,
          tag: item.backdropImageTags.first,
        );
      }
      return _resolveImageUrl(
        item,
        imageApi,
        height,
        useSeriesThumbs,
        requestScale,
      );
    }

    if (imageType == ImageType.thumb) {
      final maxW = artworkRequestWidth(
        height * 16 / 9,
        requestScale,
        ArtworkShape.landscape,
      );
      final maxH = artworkRequestWidth(
        height,
        requestScale,
        ArtworkShape.poster,
      );
      if (!useSeriesThumbs ||
          item.type == 'Video' ||
          item.type == 'MusicVideo') {
        if (item.type == 'Episode' ||
            item.type == 'Video' ||
            item.type == 'MusicVideo') {
          final videoPrimary = _resolvePrimaryImageUrl(
            item,
            imageApi,
            maxHeight: maxH,
            maxWidth: maxW,
          );
          if (videoPrimary != null) {
            return videoPrimary;
          }
        }
      }
      if (itemThumbTag != null) {
        return imageApi.getThumbImageUrl(
          item.id,
          maxWidth: maxW,
          tag: itemThumbTag,
        );
      }
      if (item.backdropImageTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          item.id,
          maxWidth: maxW,
          tag: item.backdropImageTags.first,
        );
      }
      if (useSeriesThumbs || item.type != 'Episode') {
        if (parentThumbItemId != null && parentThumbTag != null) {
          return imageApi.getThumbImageUrl(
            parentThumbItemId,
            maxWidth: maxW,
            tag: parentThumbTag,
          );
        }
        if (item.parentBackdropItemId != null &&
            item.parentBackdropImageTags.isNotEmpty) {
          return imageApi.getBackdropImageUrl(
            item.parentBackdropItemId!,
            maxWidth: maxW,
            tag: item.parentBackdropImageTags.first,
          );
        }
      }
      return _resolveLandscapeImageUrl(item, imageApi, height, requestScale);
    }

    return _resolveImageUrl(
      item,
      imageApi,
      height,
      useSeriesThumbs,
      requestScale,
    );
  }

  static String? _resolveSeriesImageForRowType(
    AggregatedItem item,
    ImageApi imageApi,
    double height,
    ImageType imageType,
    double requestScale,
  ) {
    // The banner branch below shares this width, so it has to account for the
    // banner ratio or that artwork comes back too narrow.
    final maxW =
        (height *
                (imageType == ImageType.banner ? kBannerAspectRatio : 16 / 9) *
                requestScale)
            .toInt();
    final maxH = artworkRequestWidth(height, requestScale, ArtworkShape.poster);
    final seriesId = item.seriesId;
    final seriesPrimaryTag = item.seriesPrimaryImageTag;
    final parentThumbItemId = item.rawData['ParentThumbItemId']?.toString();
    final parentThumbTag = item.rawData['ParentThumbImageTag'] as String?;
    final parentBackdropItemId = item.parentBackdropItemId;
    final parentBackdropTags = item.parentBackdropImageTags;

    if (imageType == ImageType.poster) {
      final sId = seriesId ?? item.parentPrimaryImageItemId;
      final sTag = seriesPrimaryTag ?? item.parentPrimaryImageTag;
      if (sId != null) {
        return imageApi.getPrimaryImageUrl(sId, maxHeight: maxH, tag: sTag);
      }
      return null;
    }

    if (imageType == ImageType.thumb) {
      if (parentThumbItemId != null && parentThumbTag != null) {
        return imageApi.getThumbImageUrl(
          parentThumbItemId,
          maxWidth: maxW,
          tag: parentThumbTag,
        );
      }
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
      if (seriesId != null && seriesPrimaryTag != null) {
        return imageApi.getPrimaryImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesPrimaryTag,
        );
      }
      return null;
    }

    if (imageType == ImageType.banner) {
      final seriesBannerTag =
          (item.rawData['SeriesImageTags'] as Map?)?['Banner'] as String?;
      if (seriesId != null && seriesBannerTag != null) {
        return imageApi.getBannerImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesBannerTag,
        );
      }
      if (parentThumbItemId != null && parentThumbTag != null) {
        return imageApi.getThumbImageUrl(
          parentThumbItemId,
          maxWidth: maxW,
          tag: parentThumbTag,
        );
      }
      if (parentBackdropItemId != null && parentBackdropTags.isNotEmpty) {
        return imageApi.getBackdropImageUrl(
          parentBackdropItemId,
          maxWidth: maxW,
          tag: parentBackdropTags.first,
        );
      }
      if (seriesId != null && seriesPrimaryTag != null) {
        return imageApi.getPrimaryImageUrl(
          seriesId,
          maxWidth: maxW,
          tag: seriesPrimaryTag,
        );
      }
      return null;
    }

    return null;
  }

  static String? _tagForType(AggregatedItem item, String imageType) {
    final tags = item.rawData['ImageTags'];
    if (tags is! Map) return null;
    return tags[imageType] as String?;
  }
}

/// 28.10, Sid ("vu que le swipe retour fonctionne pas pour les
/// bibliothèques, est ce qu'on peut faire un principe de chevron qui
/// développe les bibliothèques masquées et qu'on peut chevronner et
/// déchevronner ? Là, pour fermer mes bibliothèques je dois sortir de
/// l'app") - a direct, always-reachable way to collapse "Voir plus" back
/// to the pinned selection, independent of the native back gesture (which
/// she's reporting as currently not closing it). Same rotating-chevron
/// language as the sidebar's own "Bibliothèques" expand/collapse.
class _LibraryExpandToggle extends StatefulWidget {
  final bool expanded;
  final VoidCallback onToggle;
  final FocusNode? focusNode;

  /// 29.10, Sid ("chevron sur TV, je sais pas comment l'atteindre avec la
  /// télécommande") - UP from here has nowhere built in to go (the chevron
  /// sits outside the grid's own vertical-nav pipeline), so this escapes to
  /// whatever the caller wants (the row above).
  final VoidCallback? onEscapeUp;

  const _LibraryExpandToggle({
    required this.expanded,
    required this.onToggle,
    this.focusNode,
    this.onEscapeUp,
  });

  @override
  State<_LibraryExpandToggle> createState() => _LibraryExpandToggleState();
}

class _LibraryExpandToggleState extends State<_LibraryExpandToggle> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final color = AppColorScheme.onSurface.withValues(alpha: _isFocused ? 1.0 : 0.7);
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (focused) => setState(() => _isFocused = focused),
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onToggle();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey.isUpKey &&
            widget.onEscapeUp != null) {
          widget.onEscapeUp!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: InkWell(
        onTap: widget.onToggle,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: _isFocused
                ? Border.all(color: Colors.cyanAccent, width: 2.0)
                : null,
          ),
          child: AnimatedRotation(
            turns: widget.expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 250),
            child: Icon(Icons.expand_more, color: color),
          ),
        ),
      ),
    );
  }
}

class _LiveTvAction {
  final IconData icon;
  final String label;
  final String destination;

  const _LiveTvAction(this.icon, this.label, this.destination);
}

class _OverlayTopClipper extends CustomClipper<Rect> {
  const _OverlayTopClipper(this.top);

  final double top;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, top.clamp(0.0, size.height), size.width, size.height);

  @override
  bool shouldReclip(_OverlayTopClipper oldClipper) => oldClipper.top != top;
}

class _PreviewCardShell extends StatelessWidget {
  final Widget card;
  final double width;
  final double aspectRatio;
  final bool showVideo;
  final bool useMedia3;
  final VideoController? controller;
  final int? appleTvTextureId;
  final bool isFocused;
  final Color focusColor;

  const _PreviewCardShell({
    required this.card,
    required this.width,
    required this.aspectRatio,
    required this.showVideo,
    required this.useMedia3,
    required this.controller,
    this.appleTvTextureId,
    required this.isFocused,
    required this.focusColor,
  });

  @override
  Widget build(BuildContext context) {
    if (!showVideo) {
      return card;
    }

    final Widget? previewSurface;
    if (useMedia3) {
      previewSurface = const Media3VideoView(fill: Colors.black, role: 'preview');
    } else if (appleTvTextureId != null) {
      previewSurface = FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: 1920,
          height: 1080,
          child: Texture(textureId: appleTvTextureId!),
        ),
      );
    } else if (controller != null) {
      previewSurface = Video(
        controller: controller!,
        controls: NoVideoControls,
        fit: BoxFit.cover,
        pauseUponEnteringBackgroundMode: false,
        fill: Colors.black,
      );
    } else {
      previewSurface = null;
    }

    if (previewSurface == null) {
      return card;
    }

    return SizedBox(
      width: width,
      child: Stack(
        children: [
          card,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SizedBox(
              height: width / aspectRatio,
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: AppRadius.circular(8),
                  child: ColoredBox(
                    color: AppColorScheme.background,
                    child: previewSurface,
                  ),
                ),
              ),
            ),
          ),
          if (isFocused)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: Container(
                  height: width / aspectRatio,
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.circular(8),
                    border: Border.fromBorderSide(
                      ThemeRegistry.active.borders.focusBorder.copyWith(
                        color: focusColor,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
