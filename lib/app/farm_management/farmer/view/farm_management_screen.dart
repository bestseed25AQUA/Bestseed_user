import 'package:flutter/material.dart';
import 'package:seedsuser/app/common/custom_appbar.dart';
import 'package:get/get.dart';
import 'package:seedsuser/app/common/safe_back.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/common/app_color.dart';
import 'package:seedsuser/app/common/refresh_button.dart';
import 'package:seedsuser/app/help/contact_labels.dart';
import 'package:seedsuser/app/help/help_contact_service.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/contact_us_dialog.dart';
import 'package:seedsuser/app/farm_management/farm_home/form_details_screen.dart';
import 'package:seedsuser/app/common/custom_toast.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_controller.dart';
// import 'package:seedsuser/app/farm_management/farmer/controller/former_details_controller.dart'  hide FarmListController;
import 'package:seedsuser/app/farm_management/farmer/controller/tank_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_access_model.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_list_model.dart';
import 'package:seedsuser/app/farm_management/farmer/view/farm_activity_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/view/farm_detail_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/view/add_farm_details_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/view/feed_update_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_access_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/view/access_management_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/view/setup_access_guide_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/view/tank_history_screen.dart';
import 'package:seedsuser/app/subscription/controller/subscription_controller.dart';
import 'package:seedsuser/app/subscription/model/subscription_models.dart';
import 'package:seedsuser/app/subscription/view/subscription_plans_sheet.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_options.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_intro_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_licence.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_announcement_dialog.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_cover_reminder.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/add_farm_choice_sheet.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_demo_video_card.dart';
import 'package:seedsuser/app/utils/full_screen_video.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_empty_state.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_shimmer.dart';
import 'package:seedsuser/app/utils/network_utils.dart';

class FarmManagementScreen extends StatefulWidget {
  const FarmManagementScreen({super.key});

  @override
  State<FarmManagementScreen> createState() => _FarmManagementScreenState();
}

class _FarmManagementScreenState extends State<FarmManagementScreen> {
  final FarmListController controller = farmListController;

  /// Guards the one-way handover to the empty-state screen.

  /// True only while the app-bar refresh is running.
  ///
  /// Separate from the controller's isLoading so the shimmer can be shown for
  /// a button press without also firing during a pull-to-refresh, where
  /// swapping the body out would tear the gesture away mid-pull.
  bool _refreshing = false;

  /// Shared by the farm list and its Scrollbar, so the thumb tracks the list.
  /// A Scrollbar and its scroll view must be given the SAME controller, or the
  /// bar has no position to draw and throws.
  final ScrollController _listScrollController = ScrollController();

  /// The Manager tab's list. A SEPARATE controller, because a Scrollbar and its
  /// scroll view must be one-to-one — pointing both tabs at one controller
  /// gives it two positions to draw and throws the moment the bar paints.
  final ScrollController _managedScrollController = ScrollController();
  final tankController = Get.put(TankController());

  /// Whether the add-farm button is currently checking the allowance.
  ///
  /// The check is one request, but on a slow connection a farmer will tap
  /// again; the flag turns the button into a spinner rather than firing two
  /// checks and opening two forms.
  bool _checkingAllowance = false;

  @override
  void initState() {
    super.initState();

    // Asked once when the screen opens: the add button needs the answer before
    // it is pressed, and the expiry warning belongs here as well as in a push,
    // for a farmer who denied notification permission.
    _loadSubscription();

    // The greeting: the newest announcement, and the demo video for a farmer
    // with no farms. Separate from the subscription call so a slow one does
    // not hold up the other.
    _loadIntro();
  }

  /// Fetch the announcement and demo video, then pop the announcement.
  ///
  /// The farmer sees it every time they OPEN the screen, which is why the
  /// shown-flag is cleared in [dispose] rather than kept for the session.
  Future<void> _loadIntro() async {
    await farmIntroController.load(force: true);

    if (!mounted) return;

    // The announcement comes first. Only when there is none does the cover
    // reminder get the screen, so two dialogs never stack on one open.
    final announced = await FarmAnnouncementDialog.maybeShow(context);

    if (announced || !mounted) return;

    // The list loads on the controller's own init, which can land after
    // this. Without the wait the reminder judges an empty list.
    if (farmSections.isEmpty) {
      await controller.fetchFarmList();
      if (!mounted) return;
    }

    await FarmCoverReminder.instance.maybeShow(context, _coverEntries());
  }

  List<FarmCoverEntry> _coverEntries() => farmSections
      .map(
        (farm) => FarmCoverEntry(
          name: farm.name,
          farmId: int.tryParse(farm.id),
          licence: farm.licence,
        ),
      )
      .toList();

  Future<void> _loadSubscription() async {
    await subscriptionController.load();
  }

  @override
  void dispose() {
    // Cleared on the way out: the announcement is meant to greet the farmer
    // each time they open the screen, and the flag only exists to stop it
    // reopening on top of itself during one visit.
    farmIntroController.forgetShown();

    _listScrollController.dispose();
    _managedScrollController.dispose();
    super.dispose();
  }

  /// Re-read the farm list.
  ///
  /// Held open for a minimum spell: against a local server the request comes
  /// back in single-digit milliseconds, so the button's spin would be over
  /// before it rendered and the tap would look like it did nothing.
  Future<void> _refreshList() async {
    if (_refreshing) return;

    setState(() => _refreshing = true);
    final startedAt = DateTime.now();

    try {
      await controller.fetchFarmList();
    } finally {
      // Held open long enough to be seen. Against a local server the request
      // returns in single-digit milliseconds, so the shimmer would never get a
      // frame and the tap would look like it did nothing.
      const minimumSpin = Duration(milliseconds: 700);
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed < minimumSpin) {
        await Future.delayed(minimumSpin - elapsed);
      }

      // finally, so a failed request cannot strand the screen in shimmer.
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// Open a screen and re-read the farm list once it closes.
  ///
  /// Nearly everything reachable from here changes what the cards show:
  /// recording feed moves Total Feed Used, editing a farm rewrites the
  /// generated history behind it, adding a tank changes the count. None of
  /// those returns were refreshing the list, so a farmer came back to their own
  /// change missing and had to pull-to-refresh to see it.
  ///
  /// Cheap enough to do unconditionally — one request on the way back beats
  /// trying to guess which screens changed something.
  Future<void> _openThenRefresh(Widget screen) async {
    await Get.to(() => screen);
    if (mounted) await controller.fetchFarmList();
  }

  /// The + button: open the add-farm form, or offer the packages.
  ///
  /// A farmer gets a couple of farms for free. Beyond that they need a live
  /// subscription, which is bought by ringing the helpline rather than in the
  /// app. The check happens BEFORE the form opens so nobody fills in a long
  /// form, uploads photos and is refused at the end.
  ///
  /// The status is re-read on every press rather than trusted from screen
  /// load: the farmer may have just added a farm, and — more importantly — an
  /// admin may have recorded their payment while they sat on this screen
  /// waiting for exactly that.
  Future<void> _onAddFarm() async {
    if (_checkingAllowance) return;

    // A farmer who already has farms is asked first, because the demo video
    // has no other way back once the card above the list is gone.
    //
    // Skipped entirely when there is nothing to offer — no video configured,
    // or no farms yet and the card is already on screen — so the button keeps
    // opening the form directly, exactly as before.
    final video = farmIntroController.demoVideo.value;
    final hasVideo = video != null && video.isUsable;
    final hasFarms = farmSections.isNotEmpty;

    if (hasVideo && hasFarms) {
      final choice = await showAddFarmChoiceSheet(context);

      if (!mounted || choice == null) return;

      if (choice == AddFarmChoice.watchVideo) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                FullScreenVideoPlayer(url: video.url, title: video.title),
          ),
        );
        return;
      }
      // AddFarmChoice.createFarm falls through to the usual flow below.
    }

    setState(() => _checkingAllowance = true);

    SubscriptionStatus status;
    try {
      status = await subscriptionController.load(force: true);
    } finally {
      if (mounted) setState(() => _checkingAllowance = false);
    }

    if (!mounted) return;

    if (status.canCreateFarm) {
      // Same call the button always made, plus the refresh on return so a new
      // farm appears without a pull.
      await _openThenRefresh(AddFarmerDetailsFormScreen());

      // And re-read the allowance: that farm may have been their last free
      // one, so the next press must offer the packages instead.
      if (mounted) await subscriptionController.load(force: true);
      return;
    }

    await showSubscriptionPlansSheet(context, status);
  }

  List<FarmSection> get farmSections {
    // `?? [] as List<FarmData>?` cast an empty List<dynamic>, which throws a
    // TypeError the moment it is reached — and it IS reached whenever the farm
    // list request fails, because this getter runs from build() as soon as
    // isLoading drops. A typed empty list cannot throw.
    final data = controller.farmList.value?.data ?? <FarmData>[];

    // The API returns farms oldest-first. Sort newest-first here so the most
    // recently added farm is at the TOP of the list.
    final ordered = [...data]..sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));

    return ordered.map((e) {
      return FarmSection(
        lowFeedLimit: e.lowFeedLimit ?? '',
        noOfTanks: e.noOfTanks ?? 0,
        name: e.farmName ?? "Unknown Farm",
        // Empty, not "0 kgs": the card appends " kgs" itself, so that fallback
        // rendered "0 kgs kgs" — and store being unset is not a store of zero.
        store: e.store ?? '',
        remainingStore: e.remainingStore,
        activeCount: e.activeCount.toString(),
        inactiveCount: e.inactiveCount.toString(), // Static (Not in API)
        imageUrls: e.images?.imagesList ?? [],
        id: e.id.toString(),
        stockingDate: e.stockingDate.toString(),
        totalFeedUsed: e.totalFeedUsed ?? 0,
        feedUsedBefore: e.feedUsedBefore,
        access: e.access,
        licence: e.licence,
      );
    }).toList();
  }

  /// Farms belonging in the "Farm" tab: the ones this farmer created, plus any
  /// they were made a PARTNER on. A partner stands beside the owner rather than
  /// working for them, so both sit in one list.
  List<FarmSection> _ownAndPartnered(List<FarmSection> all) =>
      all.where((f) => !f.access.isManagerGrant).toList();

  /// Farms belonging in the "Manager" tab — the ones somebody else made this
  /// farmer a manager of.
  List<FarmSection> _managed(List<FarmSection> all) =>
      all.where((f) => f.access.isManagerGrant).toList();

  @override
  Widget build(BuildContext context) {
    const Color primaryBlue = Color(0xFF007BFF);

    // A farmer with no farms STAYS here.
    //
    // This used to hand the whole screen over to a separate "Add Farm Details"
    // page, which carried none of what a new farmer actually needs — no demo
    // video, no announcement, not even the add button that the rest of the
    // screen has. The list below shows its own empty state instead, so the
    // video, the popup and the + button are all still there.
    //
    // Deliberately NOT wrapped in Obx here. Every observable this screen
    // depends on is read inside the Obx around the Scaffold body, and a GetX
    // builder that finishes without touching one throws "improper use of a
    // GetX" — the outer wrapper looked reactive while subscribing to nothing.
    return _buildFarmList(context, primaryBlue);
  }

  Widget _buildFarmList(BuildContext context, Color primaryBlue) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: CustomAppBar(
        automaticallyImplyLeading: false,
        backgroundColor: AppColors.primary,
        elevation: 0,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => safeBack(),
        ),
        title: Text(
          'Farm Management',
          style: GoogleFonts.roboto(color: Colors.white),
        ),

        actions: [
          // The shared button, as on the farm detail and tank screens.
          RefreshButton(onTap: _refreshList),
          const SizedBox(width: 16),
        ],
      ),
      body: Obx(() {
        final farms = farmSections;
        final own = _ownAndPartnered(farms);
        final managed = _managed(farms);

        final showShimmer =
            (controller.isLoading.value && farms.isEmpty) || _refreshing;

        // Cross-faded, so the list arrives rather than snapping in.
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: showShimmer
              ? const FarmListShimmer(key: ValueKey('farm-shimmer'))
              : _farmListBody(context, primaryBlue, own, managed),
        );
      }),
    );
  }

  Widget _farmScrollList(
    List<FarmSection> farms,
    ScrollController scrollController,
  ) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => controller.fetchFarmList(),
      child: Scrollbar(
        controller: scrollController,
        thumbVisibility: true,
        radius: const Radius.circular(8),
        thickness: 4,
        child: ListView.builder(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(
            top: 12,
            right: 12,
            bottom: 12,
            left: 12,
          ),
          // One filler item when the list is empty, rather than an empty
          // ListView — which renders as blank space and reads as a screen
          // that failed to load.
          itemCount: farms.isEmpty ? 1 : farms.length,
          itemBuilder: (context, index) {
            if (farms.isEmpty) {
              // Sized to the viewport so the message sits in the middle and
              // the list still scrolls far enough to trigger a refresh pull.
              return SizedBox(
                height: MediaQuery.of(context).size.height * 0.45,
                child: FarmEmptyState(
                  // The farmer, not Icons.agriculture — that glyph is a
                  // TRACTOR, which belongs to arable farming rather than a
                  // screen about shrimp and fish ponds. Kept as the fallback
                  // in case the asset ever goes missing.
                  imageAsset: 'assets/images/farmer.png',
                  icon: Icons.agriculture_rounded,
                  title: 'No farms yet',
                  message:
                      'Add your first farm to start recording feed, tanks and '
                      'harvests. Tap the + button below.',
                ),
              );
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 16.0),
              child: InkWell(
                onTap: () => _openThenRefresh(
                  FarmTankListScreen(
                    farmId: farms[index].id,
                    farmName: farms[index].name,
                    access: farms[index].access,
                  ),
                ),
                child: FarmCard(
                  farm: farms[index],
                  tankController: tankController,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tabbedLists(List<FarmSection> own, List<FarmSection> managed) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          ColoredBox(
            color: Colors.white,
            child: TabBar(
              labelColor: AppColors.primary,
              unselectedLabelColor: Colors.grey.shade600,

              indicatorSize: TabBarIndicatorSize.label,
              indicator: UnderlineTabIndicator(
                borderSide: BorderSide(color: AppColors.primary, width: 4),
                insets: const EdgeInsets.symmetric(horizontal: -24),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(3),
                ),
              ),

              dividerColor: Colors.transparent,

              labelStyle: GoogleFonts.roboto(
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: GoogleFonts.roboto(
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
              tabs: const [
                Tab(text: 'Farm'),
                Tab(text: 'Manager'),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1, color: Color(0xFFE6E8EB)),
          Expanded(
            child: TabBarView(
              children: [
                _farmScrollList(own, _listScrollController),
                _farmScrollList(managed, _managedScrollController),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _farmListBody(
    BuildContext context,
    Color primaryBlue,
    List<FarmSection> own,
    List<FarmSection> managed,
  ) {
    final showTabs = own.isNotEmpty && managed.isNotEmpty;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          // The banner strip that used to sit here is gone. Its notices are
          // announcements now — see [FarmAnnouncementDialog] — because a
          // banner is scenery and was being scrolled straight past.
          //
          // The demo video takes its place, and only for a farmer with no
          // farms yet.
          const FarmDemoVideoCard(),
          Expanded(
            child: Stack(
              children: [
                if (showTabs)
                  _tabbedLists(own, managed)
                else
                  _farmScrollList(
                    own.isNotEmpty ? own : managed,
                    _listScrollController,
                  ),

                Positioned(
                  bottom: 16,
                  right: 16,
                  child: Column(
                    children: [
                      FloatingActionButton(
                        heroTag: 'addFab',
                        backgroundColor: primaryBlue,
                        // Null while checking, which disables the button and
                        // stops a second tap opening a second form.
                        onPressed: _checkingAllowance ? null : _onAddFarm,
                        child: _checkingAllowance
                            ? const SizedBox(
                                height: 22,
                                width: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  valueColor: AlwaysStoppedAnimation(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : const Icon(Icons.add, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Fixed Contact Us button at bottom
          Padding(
            padding: const EdgeInsets.only(bottom: 16, top: 8),
            child: TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (_) => const ContactUsDialog(
                    preferredLabel: ContactLabels.farmManagementHelp,
                  ),
                );
              },
              child: Text(
                'Contact Us',
                style: GoogleFonts.roboto(
                  color: AppColors.primary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FarmCard extends StatelessWidget {
  final FarmSection farm;
  const FarmCard({super.key, required this.farm, required this.tankController});
  final TankController tankController;

  Future<void> _openThenRefresh(Widget screen) async {
    await Get.to(() => screen);
    await farmListController.fetchFarmList();
  }

  Widget _farmFigure(String label, String value) {
    return RichText(
      text: TextSpan(
        style: GoogleFonts.roboto(fontSize: 14),
        children: [
          TextSpan(
            text: label,
            style: const TextStyle(color: Colors.black),
          ),
          TextSpan(
            text: value,
            style: GoogleFonts.roboto(
              fontSize: 14,
              color: Colors.black,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _roleChip(FarmAccess access) {
    final Color color = access.isOwner
        ? AppColors.primary
        : access.isManagerGrant
        ? Colors.deepPurple.shade400
        : Colors.teal.shade700;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        access.roleLabel,
        maxLines: 1,
        style: GoogleFonts.roboto(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// Open access setup, skipping the guide once the farm has someone on it.
  Future<void> _openAccessSetup(
    BuildContext context,
    int farmId,
    FarmAccess access,
    FarmRole role,
  ) async {
    final rootNav = Navigator.of(context, rootNavigator: true);
    Navigator.pop(context);

    final controller = Get.isRegistered<FarmAccessController>()
        ? Get.find<FarmAccessController>()
        : Get.put(FarmAccessController());

    await controller.fetchMembers(farmId: farmId);

    final firstTime = controller.members.isEmpty;

    rootNav.push(
      MaterialPageRoute(
        builder: (_) => firstTime
            ? SetupAccessGuideScreen(farmId: farmId, access: access, role: role)
            : AccessManagementScreen(
                farmId: farmId,
                access: access,
                role: role,
              ),
      ),
    );
  }

  /// The "Locked" chip, with the word on it.
  ///
  /// It was a bare padlock icon, which told a farmer their farm had stopped
  /// working but not that it was about money or that they could do anything
  /// about it. Tapping it now explains which it is and offers the renewal.
  Widget _lockedChip(BuildContext context) {
    return GestureDetector(
      onTap: () => _explainLock(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.orange.shade50,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.orange.shade300),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 13, color: Colors.orange.shade900),
            const SizedBox(width: 3),
            Text(
              'Locked',
              style: GoogleFonts.roboto(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Colors.orange.shade900,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Why this ONE farm is locked, and how to get it back.
  ///
  /// The reason comes from the server so the wording can change without a
  /// store release, and it is about this farm alone: renewing brings back the
  /// farm it was bought for and no other, which is the thing farmers most
  /// often get wrong about a package.
  Future<void> _explainLock(BuildContext context) async {
    final reason =
        farm.licence.lockReason ??
        'This farm needs a subscription before more data can be recorded. '
            'Everything already recorded is safe.';

    final renew = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.lock_outline, color: Colors.orange.shade800, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                farm.name,
                style: GoogleFonts.poppins(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          reason,
          style: GoogleFonts.roboto(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Close',
              style: GoogleFonts.roboto(color: Colors.grey.shade700),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
            child: Text(
              'Renew this farm',
              style: GoogleFonts.roboto(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    if (renew != true || !context.mounted) return;

    // Named, so the request reaches admin as "renew THIS farm" rather than
    // "wants a subscription" — a package covers one farm, so without the name
    // somebody has to ring back to ask which.
    await offerSubscriptionPackages(
      context,
      farmId: int.tryParse(farm.id),
      farmName: farm.name,
    );
  }

  /// The strip above the photo when this farm is locked or running out.
  Widget _coverNotice(BuildContext context) {
    final note = farm.licence.noticeTextFor(farm.name);

    if (note == null) return const SizedBox.shrink();

    final locked = farm.licence.isLocked;
    final accent = locked ? Colors.red.shade800 : Colors.orange.shade900;
    final tint = locked ? Colors.red.shade50 : Colors.orange.shade50;
    final edge = locked ? Colors.red.shade200 : Colors.orange.shade200;

    return GestureDetector(
      onTap: () => offerSubscriptionPackages(
        context,
        farmId: int.tryParse(farm.id),
        farmName: farm.name,
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tint,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
          ),
          border: Border(bottom: BorderSide(color: edge)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              locked ? Icons.lock_outline : Icons.schedule_rounded,
              size: 16,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                note,
                style: GoogleFonts.roboto(
                  fontSize: 12.5,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 18, color: accent),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.roboto(color: Colors.white, fontSize: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(0),
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade300),
        boxShadow: [
          BoxShadow(
            offset: const Offset(1, 3),
            color: Colors.grey.withOpacity(.3),
            blurRadius: 5,
          ),
        ],
      ),
      child: Column(
        children: [
          _coverNotice(context),
          Padding(
            padding: const EdgeInsets.all(10),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                children: [
                  _FarmImageCarousel(imageUrls: farm.imageUrls),
                  Positioned(
                    top: 20,
                    right: 20,
                    child: InkWell(
                      onTap: () {
                        // Every option below needs the farm id as a number.
                        // It arrives here as a string built with `toString()`,
                        // so a farm the API returned without an id becomes the
                        // literal "null" and `int.parse` threw inside the tap
                        // callback — an unhandled exception, and the sheet
                        // simply did nothing. Resolve it once, up front.
                        final farmIdNum = int.tryParse(farm.id);
                        if (farmIdNum == null) {
                          CustomToast.error('This farm is missing its id');
                          return;
                        }

                        showFarmBottomSheet(
                          context: context,
                          farmName: farm.name,
                          access: farm.access,
                          onAddTankQty: () {
                            Navigator.pop(context);
                            tankController.getTankList(farm.id);
                            _openThenRefresh(
                              FeedUpdateScreen(
                                farmId: farm.id,
                                access: farm.access,
                              ),
                            );
                          },

                          onHistory: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => FarmActivityScreen(
                                  farmId: farm.id,
                                  farmName: farm.name,
                                ),
                              ),
                            );
                          },

                          // One entry point per role. The role is chosen HERE
                          // and carried through to the access list and the
                          // add form, so it is never asked for twice.
                          onManagerAccess: () => _openAccessSetup(
                            context,
                            farmIdNum,
                            farm.access,
                            FarmRole.manager,
                          ),

                          onPartnerAccess: () => _openAccessSetup(
                            context,
                            farmIdNum,
                            farm.access,
                            FarmRole.partner,
                          ),

                          onEditFarm: () {
                            Navigator.pop(context);
                            _openThenRefresh(
                              AddFarmerDetailsFormScreen(
                                farmData: FarmData(
                                  id: farmIdNum,
                                  farmName: farm.name,
                                  farmerId: farmIdNum,
                                  images: FarmImages(
                                    imagesList: farm.imageUrls,
                                  ),
                                  stockingDate: farm.stockingDate,
                                  store: farm.store,
                                  // What is LEFT, which is what the edit form
                                  // puts in the Store box.
                                  //
                                  // This FarmData is assembled by hand rather
                                  // than coming from the API, and this field
                                  // was simply left out — so the form fell
                                  // back to the raw `store`, the total ever
                                  // put in. A farm holding 4,850 of its
                                  // original 5,000 opened the form reading
                                  // 5,000, and saving it put the 150 already
                                  // fed back into the shed.
                                  remainingStore: farm.remainingStore,
                                  noOfTanks: farm.noOfTanks,
                                  // The real field. It used to read
                                  // `farm.feedUsed`, which happened to hold the
                                  // low-feed limit too — right value, wrong
                                  // name, and it would have started filling the
                                  // edit form with the feed total the moment
                                  // that field was corrected.
                                  lowFeedLimit: farm.lowFeedLimit,
                                  // Without this the edit form showed an empty
                                  // "Feed Already Used" box on a farm that has
                                  // weeks of history.
                                  totalFeedUsed: farm.totalFeedUsed,
                                  feedUsedBefore: farm.feedUsedBefore,
                                ),
                              ),
                            );
                          },

                          onRenew: () => offerSubscriptionPackages(
                            context,
                            farmId: int.tryParse(farm.id),
                            farmName: farm.name,
                          ),

                          onDeleteFarm: () async {
                            Navigator.pop(context);

                            // The shared instance — the same object the list
                            // above is watching, so the refresh is visible.
                            if (await farmListController.deleteFarm(
                              farmId: farm.id,
                            )) {
                              await farmListController.fetchFarmList();
                            }
                          },
                        );
                      },
                      child: Container(
                        height: 30,
                        width: 30,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              offset: Offset(1, 3),
                              color: Colors.grey.withOpacity(.3),
                            ),
                          ],
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.more_vert),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            // Less at the TOP than the sides: the image's padding above already
            // separates the two, so a full 16 here doubled the gap.
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: _buildStatusChip(
                              'Active - ${farm.activeCount}',
                              Colors.green,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: _buildStatusChip(
                              'Inactive - ${farm.inactiveCount}',
                              Colors.red,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (farm.access.locked) ...[
                          _lockedChip(context),
                          const SizedBox(width: 8),
                        ],
                        _roleChip(farm.access),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    farm.name,
                    style: GoogleFonts.roboto(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Wrap, not Row.
                //
                // A Row had to trim one of these to fit, and what it trimmed
                // was the end of the line — the FIGURE. "Total Feed Used:
                // 300…" is worse than useless: it reads as a number. A Wrap
                // never truncates; the two sit side by side while they fit and
                // the second drops to its own line when they do not, so the
                // full count is always readable.
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    _farmFigure(
                      "Total Feed Used: ",
                      '${farm.totalFeedUsedLabel} kgs',
                    ),
                    // Named as the farm's own header names it, since it is now
                    // the same number — "Store" beside a remainder invited the
                    // reading that nothing had been used.
                    _farmFigure("Store: ", farm.storeLabel),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ChatbotWidget extends StatelessWidget {
  const ChatbotWidget({super.key});

  @override
  Widget build(BuildContext context) {
    // Define the primary color to match the app's theme
    const Color primaryBlue = Color(0xFF007BFF);

    return Container(
      // Margin to slightly lift it above the floating action buttons
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16.0),
      // A hard 320 is wider than the usable width of a small phone once the
      // surrounding padding is taken off, so the card overflowed there. Cap it
      // instead, and let it shrink on anything narrower.
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        boxShadow: [
          // Shadow to make the card look elevated, matching the visual style
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            spreadRadius: 2,
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize
            .min, // Ensures the column only takes needed vertical space
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Robot Icon and Title
          Row(
            children: [
              const Icon(
                Icons.smart_toy_outlined,
                color: primaryBlue,
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Hi ! I\'m Bestseed Bot',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.roboto(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.blueGrey.shade800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Description/Greeting Message
          Text(
            'I am here to help you – what do you need today?',
            style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
          ),
          const SizedBox(height: 20),

          // Action Buttons: Chat and Voice assist
          //
          // Wrap rather than Row: at a larger system font size the two buttons
          // are wider than the card and a Row overflowed. This drops "Voice
          // assist" onto its own line instead.
          // Full width, so the Wrap has room to centre within.
          //
          // The parent Column is crossAxisAlignment.start — which the heading
          // and body text want — so without this the Wrap shrank to the width
          // of its one button and sat against the left edge, and its own
          // `center` had nothing to centre inside.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              // center, not spaceAround: with Voice assist hidden there is only
              // one button, and spaceAround's intent (spread several evenly) no
              // longer describes what this row is doing.
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                // Chat Button
                OutlinedButton.icon(
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Chat'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: primaryBlue,
                    side: const BorderSide(color: primaryBlue),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _openWhatsAppChat(context),
                ),
                // Voice Assist Button — hidden for now, wanted later.
                // _showVoiceAssistanceModal below is kept for the same reason.
                // OutlinedButton.icon(
                //   icon: const Icon(Icons.mic_none),
                //   label: const Text('Voice assist'),
                //   style: OutlinedButton.styleFrom(
                //     foregroundColor: primaryBlue,
                //     side: const BorderSide(color: primaryBlue),
                //     padding: const EdgeInsets.symmetric(
                //       horizontal: 18,
                //       vertical: 10,
                //     ),
                //     shape: RoundedRectangleBorder(
                //       borderRadius: BorderRadius.circular(8),
                //     ),
                //   ),
                //   onPressed: () {
                //     _showVoiceAssistanceModal(context);
                //   },
                // ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Open WhatsApp on the support number the admin panel stores.
  ///
  /// Same contact the farm's Contact Us popup uses — the farm-management slot,
  /// falling back to the first active contact when that slot is unset.
  Future<void> _openWhatsAppChat(BuildContext context) async {
    final contacts = await fetchActiveHelpContacts();

    final picked = contacts.isEmpty
        ? null
        : contacts.firstWhere(
            (c) =>
                contactLabelMatches(c.label, ContactLabels.farmManagementHelp),
            orElse: () => contacts.first,
          );

    final number = picked?.whatsapp?.trim();

    // Said out loud rather than silently doing nothing: launchHelpWhatsApp
    // would build "wa.me/" with no number and the tap would look broken.
    if (number == null || number.isEmpty) {
      CustomToast.error('No WhatsApp number configured yet');
      return;
    }

    await launchHelpWhatsApp(number);
  }

  /// Kept for the Voice assist button, which is commented out above until
  /// that feature is wanted again.
  // ignore: unused_element
  void _showVoiceAssistanceModal(BuildContext context) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true, // Allow dismissing by tapping outside
      barrierLabel: '',
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation1, animation2) {
        // Use a semi-transparent background over the content
        return const VoiceAssistanceModal();
      },
    );
  }
}

class VoiceAssistanceModal extends StatelessWidget {
  const VoiceAssistanceModal({super.key});

  @override
  Widget build(BuildContext context) {
    // This widget renders the floating card on top of the underlying screen.
    return Center(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Header Row (Voice assistance title and close button)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Voice assistance',
                    style: GoogleFonts.roboto(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.black54),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 30),

              // Microphone Icon (Pulsating effect simulation)
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.blue.shade100.withOpacity(0.5),
                  border: Border.all(color: Colors.blue.shade300, width: 2),
                ),
                child: Center(
                  child: Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.blue.shade600,
                    ),
                    child: const Icon(Icons.mic, color: Colors.white, size: 35),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Listening/Recognized Text
              Text(
                'Show ...',
                style: GoogleFonts.roboto(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 50),
            ],
          ),
        ),
      ),
    );
  }
}

/// The per-farm options sheet.
///
/// Every option is always listed. [access] decides which are LIVE and which
/// are masked — greyed out, padlocked, and answering a tap with the reason
/// rather than opening. Every action is gated server-side too; leaving them all
/// live meant a partner with view access could tap Delete farm and be told
/// "Failed to delete", a 403 dressed up as a fault. Removing them instead hid
/// the fact that the feature exists at all, so a manager could not tell a
/// missing permission from a missing feature. The rules mirror the API exactly:
///
///   * Add today's quantity → create access
///   * Edit farm details    → edit access
///   * Delete farm          → delete access
///   * Set Up Access (either role) → anyone holding access may pass on what
///     they hold, capped server-side at their own permissions.
void showFarmBottomSheet({
  required BuildContext context,
  required String farmName,
  required FarmAccess access,
  required VoidCallback onAddTankQty,
  required VoidCallback onHistory,
  required VoidCallback onManagerAccess,
  required VoidCallback onPartnerAccess,
  required VoidCallback onEditFarm,
  required VoidCallback onDeleteFarm,
  VoidCallback? onRenew,
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    useSafeArea: true,
    builder: (context) {
      String denied(String otherwise) => access.locked
          ? 'This farm is read-only until you renew your subscription.'
          : otherwise;

      final VoidCallback? onLocked = access.locked && onRenew != null
          ? () {
              Navigator.pop(context);
              onRenew();
            }
          : null;

      return SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(22),
              topRight: Radius.circular(22),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              /// Header Title and Close Button
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Expanded: a farm name long enough to reach the close
                  // button pushed it off the sheet and overflowed the row.
                  Expanded(
                    child: Text(
                      farmName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: const Icon(Icons.close, size: 24),
                  ),
                ],
              ),

              // What a manager or partner actually holds on this farm.
              //
              // Only for them: an owner holds everything, so six chips saying
              // so is noise on the farm they own. Someone working a farm for
              // somebody else has no other way to see what they were given —
              // they found out by tapping a row and being refused.
              if (access.locked) _sheetLockedNotice(onLocked),

              if (!access.isOwner) ..._sheetAccessSummary(access),

              const SizedBox(height: 10),

              // Recording feed is a create, not an edit — matches
              // `farm.access:create` on /tanks/add-todays-tanks-quantity.
              _sheetItem(
                icon: Icons.layers,
                title: "Add today's tanks quantity",
                onTap: onAddTankQty,
                // create OR edit, matching the endpoint behind it. This row was
                // left on create alone when the two were joined, so a manager
                // given edit found the way IN to the feed screen padlocked even
                // though every control on that screen was open to them.
                enabled: access.canCreate || access.canEdit,
                onDenied: onLocked,
                deniedMessage: denied(
                  "You don't have access to record feed on this farm.",
                ),
              ),

              // One row per role, each carrying the role all the way through
              // to the access list and the add form.
              //
              // This was three rows: a combined "Manager or Partner" setup,
              // plus separate Partners and Manager entries that opened the old
              // address-book screens. The farmer had to pick the role twice —
              // once here and again in a dropdown — and the two list screens
              // showed people who did not necessarily hold any access.
              //
              // Not owner-only: the members endpoint lets anyone with access
              // pass on what they hold, so a manager can appoint someone too.
              // Sharing the farm is for the owner and their partners. A
              // manager is staff: they work the farm, they do not decide who
              // else gets it. The message says which of the two reasons
              // applies, because "you hold no access to pass on" told a
              // manager something plainly untrue — they hold plenty.
              // Who changed what, last 15 days.
              //
              // Same audience as giving access away, and for the same reason:
              // auditing the farm is a "this is my farm" action, not a
              // "I work here" one. A manager's changes are IN the history;
              // appearing in it and being able to read it are different
              // things, and the server refuses them either way.
              _sheetItem(
                icon: Icons.history,
                title: "Farm History",
                onTap: onHistory,
                enabled: access.canViewHistory,
                deniedMessage: access.isManagerGrant
                    ? "Only the farm owner or a partner can view the farm history."
                    : "You hold no access on this farm.",
              ),

              _sheetItem(
                icon: Icons.person,
                title: "Set Up Access for Manager",
                onTap: onManagerAccess,
                enabled: access.canShareAccess,
                onDenied: onLocked,
                deniedMessage: denied(
                  "You need create access on this farm to give someone access.",
                ),
              ),

              _sheetItem(
                icon: Icons.group,
                title: "Set Up Access for Partner",
                onTap: onPartnerAccess,
                enabled: access.canShareAccess,
                onDenied: onLocked,
                deniedMessage: denied(
                  "You need create access on this farm to give someone access.",
                ),
              ),

              // Masked for MANAGERS, whatever else they hold.
              //
              // A manager runs the farm day to day — feed, tanks, the store —
              // but the farm's own details are the owner's, and a partner
              // stands beside the owner rather than working for them, so a
              // partner keeps it. Their Edit access still covers everything
              // else it covered before; this one row is the exception.
              _sheetItem(
                icon: Icons.edit,
                title: "Edit farm Details",
                onTap: onEditFarm,
                enabled: access.canEdit && !access.isManagerGrant,
                onDenied: onLocked,
                deniedMessage: denied(
                  access.isManagerGrant
                      ? "Managers can't change farm details. The owner or a partner can."
                      : "You don't have edit access to this farm.",
                ),
              ),

              _sheetItem(
                icon: Icons.delete,
                title: "Delete farm",
                iconColor: Colors.red,
                textColor: Colors.red,
                enabled: access.canDelete,
                onDenied: onLocked,
                deniedMessage: denied(
                  "You don't have delete access to this farm.",
                ),
                onTap: () {
                  showDialog(
                    context: context,
                    barrierDismissible:
                        false, // User must tap a button to close
                    builder: (BuildContext context) {
                      return CustomConfirmationDialog(ontapYes: onDeleteFarm);
                    },
                  );
                },
              ),

              // Says why the rows above are greyed out. Without it a manager
              // sees four padlocks and no explanation.
              if (!access.locked &&
                  !access.canCreate &&
                  !access.canEdit &&
                  !access.canDelete &&
                  !access.canShareAccess)
                Padding(
                  padding: const EdgeInsets.only(top: 6.0, bottom: 12.0),
                  child: Text(
                    'You have view-only access to this farm.',
                    style: GoogleFonts.roboto(
                      fontSize: 15,
                      color: Colors.grey.shade600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Why every write on this farm is padlocked.
Widget _sheetLockedNotice(VoidCallback? onTap) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline, size: 18, color: Colors.orange.shade900),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Read-only until you renew',
                  style: GoogleFonts.roboto(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.orange.shade900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'This farm is beyond your free allowance and your package has '
                  'ended. You can still open it, harvest the tanks running in it '
                  'and download reports. Tap to see the packages.',
                  style: GoogleFonts.roboto(
                    fontSize: 12,
                    height: 1.4,
                    color: Colors.orange.shade900,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: Colors.orange.shade900,
          ),
        ],
      ),
    ),
  );
}

/// What this farmer may do on the farm, as chips above the action list.
///
/// Returns the rows to splice into the sheet's column, so the caller keeps its
/// own spacing. Empty when there is nothing worth saying.
///
/// Just the permissions — the role badge and "Your access" heading that used to
/// sit over them are gone. The sheet is opened from a card that already carries
/// the role, and a second "Manager" label on top of the same farm read as the
/// app labouring the point.
///
/// The wording is lifted from the Setup Access form's own toggles, so someone
/// reading this sees the words they were shown when the permission was granted.
List<Widget> _sheetAccessSummary(FarmAccess access) {
  final labels = <String>[
    if (access.canView) 'View',
    if (access.canEdit) 'Edit',
    if (access.canChangeTankStatus) 'Tank active / inactive',
    if (access.canEditTotalFeed) 'Store stock',
    if (access.canCreate) 'Create',
    if (access.canDelete) 'Delete',
  ];

  return [
    const SizedBox(height: 10),
    if (labels.isEmpty)
      Text(
        'No permissions have been given to you on this farm yet.',
        style: GoogleFonts.roboto(fontSize: 12, color: Colors.grey.shade600),
      )
    else
      // Wrap, not a Row: six chips do not fit one line on a narrow phone, and
      // a Row would overflow rather than move them down.
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final label in labels)
            _accessSummaryChip(
              label,
              // Delete is the one that destroys work, so it is the one that
              // should not look like the rest.
              label == 'Delete' ? Colors.red.shade700 : AppColors.primary,
            ),
        ],
      ),
  ];
}

Widget _accessSummaryChip(String label, Color colour) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: colour.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: colour.withValues(alpha: 0.35)),
    ),
    child: Text(
      label,
      style: GoogleFonts.roboto(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: colour,
      ),
    ),
  );
}

/// Single tile widget inside sheet
/// One row of the farm options sheet.
///
/// [enabled] false renders the row MASKED rather than removing it: greyed out,
/// with a padlock where the chevron would be, and a tap that explains itself
/// instead of opening anything. Hiding a row left a manager wondering whether
/// the app had lost the feature or the farm had never had it; showing it
/// greyed says plainly that the action exists and they were not given it.
///
/// [deniedMessage] names the missing permission, so the answer is specific
/// rather than a blanket "not allowed".
Widget _sheetItem({
  required IconData icon,
  required String title,
  required VoidCallback onTap,
  Color? iconColor,
  Color? textColor,
  bool enabled = true,
  String? deniedMessage,
  VoidCallback? onDenied,
}) {
  // One grey for the icon, the text and the padlock, so the whole row reads as
  // a single unavailable thing rather than three faded pieces.
  final disabledGrey = Colors.grey.shade400;

  return InkWell(
    onTap: enabled
        ? onTap
        : onDenied ??
              () => CustomToast.info(
                deniedMessage ?? "You don't have access to do this.",
              ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12.0),
      child: Row(
        children: [
          Icon(
            icon,
            color: enabled ? (iconColor ?? Colors.black) : disabledGrey,
            size: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                color: enabled ? (textColor ?? Colors.black) : disabledGrey,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          // The padlock is the mask: an arrow on a row that goes nowhere reads
          // as a bug.
          Icon(
            enabled ? Icons.arrow_forward_ios : Icons.lock_outline,
            size: enabled ? 16 : 18,
            color: enabled ? null : disabledGrey,
          ),
        ],
      ),
    ),
  );
}

// --- Custom Confirmation Dialog Widget ---
class CustomConfirmationDialog extends StatelessWidget {
  const CustomConfirmationDialog({super.key, required this.ontapYes});
  final VoidCallback ontapYes;
  @override
  Widget build(BuildContext context) {
    return Dialog(
      // The shape defines the rounded corners for the entire dialog box
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20.0)),
      // Use a custom child widget to build the content
      child: Padding(
        padding: const EdgeInsets.only(top: 32.0, bottom: 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min, // Keep the dialog size minimal
          children: <Widget>[
            // 1. Large Red Icon (The central "X")
            Container(
              width: 80,
              height: 80,
              decoration: const BoxDecoration(
                color: Color(0xFFE53935), // A strong red color
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close, // Or Icons.clear, which looks like a cross
                color: Colors.white,
                size: 60,
              ),
            ),
            const SizedBox(height: 30),

            // 2. Confirmation Text
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 24.0),
              child: Text(
                'Are you sure you want to delete this Farm',
                textAlign: TextAlign.center,
                style: GoogleFonts.roboto(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: Colors.black,
                ),
              ),
            ),
            const SizedBox(height: 30),

            // 3. Action Buttons (Yes/No)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  // No Button
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.of(context).pop(false); // Pop with 'false'
                      },
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(color: Colors.grey.shade300),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        'No',
                        style: GoogleFonts.roboto(
                          fontSize: 16,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Yes Button (The image style suggests it's a solid/primary color button)
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop(true);
                        ontapYes();
                        // Pop with 'true'
                        // Execute delete logic here
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(
                          0xFFE3F2FD,
                        ), // A very light blue
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        side: const BorderSide(
                          color: Color(0xFF64B5F6),
                        ), // Medium blue border
                      ),
                      child: Text(
                        'Yes',
                        style: GoogleFonts.roboto(
                          fontSize: 16,
                          color: Color(0xFF1976D2),
                        ), // Darker blue text
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FarmSection {
  final String name;
  final String store;
  final String activeCount;
  final String inactiveCount;
  final List<String> imageUrls;
  final String id;
  final int noOfTanks;
  final String stockingDate;
  final String lowFeedLimit;

  /// Feed recorded against the farm so far — the sum of every feed entry.
  ///
  /// The same figure the farm detail screen shows in its header, because both
  /// come from the same `Feed::sum('feed_quantity')` server-side.
  final num totalFeedUsed;

  /// [totalFeedUsed] without a pointless ".0" on a whole number.
  String get totalFeedUsedLabel => totalFeedUsed % 1 == 0
      ? totalFeedUsed.toStringAsFixed(0)
      : totalFeedUsed.toStringAsFixed(2);

  /// What is LEFT of the stock, as the farm detail screen shows it.
  final num? remainingStore;

  /// The remaining stock, or an em dash when the farmer has not entered one.
  ///
  /// What is LEFT, not what was put in: the raw store figure never moves as
  /// feed is recorded, so the card read as though nothing had been used while
  /// the farm's own header showed the remainder correctly.
  ///
  /// Store is optional, so this can genuinely be unset — which is not the same
  /// as a remainder of zero and should not be shown as one. Falls back to the
  /// raw figure only if the server sent no remainder at all.
  String get storeLabel {
    final left = remainingStore;
    if (left != null) {
      return '${left % 1 == 0 ? left.toStringAsFixed(0) : left.toStringAsFixed(2)} kgs';
    }

    return store.trim().isEmpty ? '—' : '$store kgs';
  }

  /// The figure entered as "feed already used", if any.
  final num? feedUsedBefore;

  /// What the logged-in farmer may do with this farm — owner, or a manager or
  /// partner with whatever the grant gave them.
  final FarmAccess access;

  /// Whether this farm is paid for, and what to say when it is not.
  ///
  /// Distinct from [access]: access says who this person is, licence says
  /// whether the farm is covered. A farm can be entirely theirs and still
  /// locked, and the card has to tell the two apart — "you cannot do this"
  /// and "this farm needs renewing" call for completely different actions.
  final FarmLicence licence;

  FarmSection({
    this.access = const FarmAccess.ownerFallback(),
    this.licence = FarmLicence.unknown,
    required this.lowFeedLimit,
    required this.noOfTanks,
    this.totalFeedUsed = 0,
    this.feedUsedBefore,
    this.remainingStore,
    required this.name,
    required this.store,
    required this.activeCount,
    required this.inactiveCount,
    required this.imageUrls,
    required this.stockingDate,
    required this.id,
  });
}

/// The farm photo on a farm card.
///
/// A farm can have several images; the card used to render only `imageUrls[0]`
/// with no way to reach the rest. This pages through them and shows a counter
/// when there is more than one, matching the edit form's carousel.
class _FarmImageCarousel extends StatefulWidget {
  final List<String> imageUrls;

  const _FarmImageCarousel({required this.imageUrls});

  @override
  State<_FarmImageCarousel> createState() => _FarmImageCarouselState();
}

class _FarmImageCarouselState extends State<_FarmImageCarousel> {
  final PageController _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Shown only while an image is genuinely in flight.
  Widget _loading() => const AppShimmer(
    child: ShimmerBlock(height: 150, width: double.infinity, radius: 0),
  );

  /// Shown when there is no image, or the one on file will not load.
  ///
  /// Still deliberately NOT a stock photo: falling back to farmer_fish.png
  /// made a farm look like it had an image that was not the one the farmer
  /// uploaded. But a shimmer was wrong here too — it never resolves, so an
  /// imageless farm looked permanently stuck mid-load. Farm photos are
  /// optional, so "no photo" is a normal resting state and should look
  /// settled rather than pending.
  Widget _placeholder(String label) => Container(
    height: 150,
    width: double.infinity,
    color: Colors.grey.shade100,
    alignment: Alignment.center,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.photo_outlined, size: 30, color: Colors.grey.shade400),
        const SizedBox(height: 6),
        Text(
          label,
          style: GoogleFonts.roboto(fontSize: 12, color: Colors.grey.shade500),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final urls = widget.imageUrls;

    if (urls.isEmpty) {
      return _placeholder('No photos added');
    }

    return SizedBox(
      height: 150,
      width: double.infinity,
      child: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: urls.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => Image.network(
              // Stored urls may name an old host — re-pointed at this server.
              resolveMediaUrl(urls[i]),
              height: 150,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (c, e, st) => _placeholder('Image unavailable'),
              loadingBuilder: (context, child, progress) =>
                  progress == null ? child : _loading(),
            ),
          ),

          // Only worth showing when there is somewhere to swipe to.
          if (urls.length > 1)
            Positioned(
              bottom: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  "${_index + 1}/${urls.length}",
                  style: GoogleFonts.roboto(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),

          if (urls.length > 1)
            Positioned(
              bottom: 10,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  urls.length,
                  (i) => AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    height: 6,
                    width: i == _index ? 16 : 6,
                    decoration: BoxDecoration(
                      color: i == _index
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(3),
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
