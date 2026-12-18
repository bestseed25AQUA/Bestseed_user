import 'dart:convert';
import 'package:get/get.dart';
import 'package:get/get_connect/http/src/utils/utils.dart';
import 'package:seedsuser/app/common/custom_toast.dart';
import 'package:seedsuser/app/farm_management/farmer/model/feed_store_model.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_feed_history_response.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_list_model.dart';
import 'package:seedsuser/app/utils/network_config.dart';
import 'package:seedsuser/app/utils/network_utils.dart';

class TankController extends GetxController {
  var isLoading = true.obs;
  Rx<TankListModel?> farmList = Rx<TankListModel?>(null);

  /// Fetch the tanks of a farm.
  ///
  /// [silent] refreshes the data WITHOUT raising `isLoading`. Screens swap
  /// their whole body for a shimmer while that flag is up, so a refresh after
  /// saving one tank used to blank and rebuild the entire list — losing the
  /// scroll position and anything typed into the other cards. The save already
  /// shows its own overlay, so the follow-up refresh should be invisible.
  /// This farm's tanks, with one DAY's feed and note attached to each.
  ///
  /// [date] (Y-m-d) picks the day; omitted means today. The Add-feed screen
  /// uses it to fill in a day that was missed — the server answers with that
  /// day's meals, so the screen shows what is already recorded rather than a
  /// blank form that would add duplicates.
  Future<void> getTankList(
    String farmId, {
    bool silent = false,
    String? date,
  }) async {
    try {
      if (!silent) isLoading.value = true;

      final response = await getRequest(
        endPoint:
            "${NetworkConfig.baseURL}/farmer/farms/$farmId/tanks"
            "${date == null ? '' : '?date=$date'}",
        headers: await buildHeader(),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = json.decode(response.body);
        farmList.value = TankListModel.fromJson(data);
        if (!silent) CustomToast.success('Tank Feched Successfully');
      } else if (response.statusCode == 404) {
        // The API answers 404 when a farm has no tanks; without this the
        // previous list would linger after the last tank was removed.
        farmList.value = TankListModel(data: []);
      } else {
        // Anything else went unreported: the screen simply kept whatever it
        // had and the farmer had no way to tell the list was stale.
        CustomToast.error('Failed to fetch tank list');
      }
    } catch (e) {
      CustomToast.error('Failed to fetch tank list');
    } finally {
      if (!silent) isLoading.value = false;
    }
  }

  /// The `message` out of an error response, or null if there isn't one.
  ///
  /// Only ever used to REPLACE a generic failure toast, so anything
  /// unexpected — HTML from a proxy, an empty body, a validation payload with
  /// no message — falls back to the caller's own wording rather than putting
  /// a fragment of a server response in front of a farmer.
  String? _serverMessage(String body) {
    try {
      final decoded = json.decode(body);

      if (decoded is Map && decoded['message'] is String) {
        final message = (decoded['message'] as String).trim();
        if (message.isNotEmpty) return message;
      }
    } catch (_) {
      // Not JSON. Nothing to show.
    }

    return null;
  }

  RxBool isAddingTodayTankQuntity = false.obs;
  Future<bool> addTodayTankQuntity({
    required String feedQty,
    required String mealQty,
    required String tankId,
    String? date,
    String? feedId,
    String? mealId,
    String? farmId,
  }) async {
    Map<String, String>? body = {
      "meals": mealQty,
      "feed_quantity": feedQty,
      'tank_id': tankId.toString(),
      if (date != null) "feed_date": date,
      // With this the server updates that row; without it every "edit" was
      // saved as a brand-new entry and the old one stayed behind.
      if (feedId != null && feedId.isNotEmpty) "feed_id": feedId,
    };
    String endPoint =
        "${NetworkConfig.baseURL}/farmer/tanks/add-todays-tanks-quantity";
    //  return false;
    try {
      isAddingTodayTankQuntity(true);
      final response = await postRequest(
        endPoint: endPoint,
        headers: await buildHeader(),
        body: body,
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (farmId != null) {
          getTankList(farmId, silent: true);

          // The header's Total Feed Used and Remaining Stock come from the
          // feed-store endpoint, not the tank list, so refreshing only the
          // tanks left the figures above them stale.
          getFeedStore(farmId, silent: true);
        }

        CustomToast.success('Tank Save Successfully');
        return true;
      } else {
        // The server's own sentence, when it sent one.
        //
        // Every failure used to read "Failed to save tank", which told the
        // farmer nothing — including the one failure they can actually act
        // on: a feed store too empty to cover the meal. That message names
        // the kilos left and what to do, so it has to reach them.
        CustomToast.error(_serverMessage(response.body) ?? 'Failed to save tank');
      }
    } catch (e) {
      CustomToast.error('Failed to save tank');
    } finally {
      isAddingTodayTankQuntity(false);
    }
    return false;
  }

  RxBool isUpdatingTankStatus = false.obs;

  /// Start or finish a tank's crop cycle.
  ///
  /// Deactivating closes the running batch — its feed drops out of the farm's
  /// total and the tank screen goes read-only, with the report still available.
  /// Activating opens a NEW batch from [stockingDate], starting at zero; a date
  /// in the past also takes [feedUsedBefore] so the days already gone are
  /// filled in, exactly as a newly added tank is.
  Future<bool> updateTankStatus({
    String? tankId,
    required int status,
    required String farmId,
    String? stockingDate,
    String? feedUsedBefore,

    /// What the crop weighed, when harvesting. Null means "not weighed" — the
    /// server leaves the stored figure alone rather than recording a zero.
    double? harvestQuantity,

    /// Pieces per kilogram at harvest, the measure the crop is priced on.
    /// Null means "not recorded", with the same leave-it-alone rule.
    int? harvestCount,
  }) async {
    isUpdatingTankStatus(true);
    try {
      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank/status",
        headers: await buildHeader(),
        body: {
          "status": status,
          "tank_id": tankId,
          // Only meaningful when activating; the server ignores them otherwise.
          if (stockingDate != null && stockingDate.isNotEmpty)
            "stocking_date": stockingDate,
          if (feedUsedBefore != null && feedUsedBefore.isNotEmpty)
            "feed_used_before": feedUsedBefore,
          // Only meaningful when harvesting. Omitted when null so a blank box
          // does not overwrite a weight recorded earlier.
          if (harvestQuantity != null) "harvest_quantity": harvestQuantity,
          if (harvestCount != null) "harvest_count": harvestCount,
        },
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        // Silent for the same reason as the save above: the toggle has its own
        // overlay, so the refresh must not blank the screen behind it.
        getTankList(farmId, silent: true);

        // Harvesting closes the tank's crop, and a finished crop's feed drops
        // out of the farm's running total — so the header has to be re-read,
        // not just the tank cards.
        getFeedStore(farmId, silent: true);

        CustomToast.success('Tank Updated Successfully');
        return true;
      } else {
        CustomToast.error('Failed to update tank');
      }
    } catch (e) {
      CustomToast.error('Failed to update tank');
    } finally {
      isUpdatingTankStatus(false);
    }
    return false;
  }

  RxBool isDownloading = false.obs;
  Future<String?> getReport({String? tankId}) async {
    isDownloading(true);
    try {
      // POST with the tank id. This used to be a GET with no body, which the
      // route rejects with 405 (it is POST-only), so a report was never
      // generated and the Download button did nothing.
      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/download-tank-feed-report",
        headers: await buildHeader(),
        body: {'tank_id': tankId},
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final link = jsonDecode(response.body)['download_link'];

        // The backend builds this from APP_URL, which on a dev machine is
        // usually 127.0.0.1 — the phone itself, where no server is running.
        // Re-point it at the host this build actually talks to, the same way
        // farm images are handled.
        if (link != null) return resolveMediaUrl(link.toString());
      }

      // Previously this fell back to a hardcoded CSV URL on another server,
      // so a failure looked like a success and handed the download a link to
      // a file that was not the user's report. Fail honestly instead.
      CustomToast.error('Could not generate the feed report');
    } catch (e) {
      CustomToast.error('Someting went wrong');
    } finally {
      isDownloading(false);
    }
    return null;
  }

  /// The crop cycle number in a tank-history response, or null on a server
  /// that predates batches.
  int? _batchNo(dynamic body) {
    final batch = body is Map ? body['batch'] : null;
    if (batch is! Map) return null;
    return int.tryParse('${batch['batch_no']}');
  }

  /// Whether that cycle is still running.
  ///
  /// Defaults to TRUE when the field is absent, so a response from a server
  /// without batches leaves the history editable rather than silently locking
  /// every tank behind a finished-batch banner.
  bool _batchActive(dynamic body) {
    final batch = body is Map ? body['batch'] : null;
    if (batch is! Map) return true;
    return batch['is_active'] != false;
  }

  var isTankHistoryLoading = true.obs;
  Rx<TankFeedHistoryResponse?> tankHistoryData = Rx<TankFeedHistoryResponse?>(
    null,
  );

  /// Remove an already-recorded feed entry.
  ///
  /// Like the edit, this has to go through the API: the row exists in two
  /// tables and the tank's total has to be recomputed from what remains.
  Future<bool> deleteFeedEntry({
    required int historyId,
    required String tankId,
  }) async {
    try {
      isAddingTodayTankQuntity(true);

      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank-feed-entry/delete",
        headers: await buildHeader(),
        body: {'history_id': historyId.toString(), 'tank_id': tankId},
      );

      if (response.statusCode == 200) {
        CustomToast.success('Feed entry deleted');
        return true;
      }

      CustomToast.error('Could not delete the entry');
    } catch (e) {
      CustomToast.error('Could not delete the entry');
    } finally {
      isAddingTodayTankQuntity(false);
    }

    return false;
  }

  /// Correct an already-recorded feed entry.
  ///
  /// Feed lives in two tables server-side, so this cannot be a local edit —
  /// the endpoint keeps both in step and recomputes the tank's total.
  Future<bool> updateFeedEntry({
    required int historyId,
    required String tankId,
    required String meals,
    required String feedQuantity,
  }) async {
    try {
      isAddingTodayTankQuntity(true);

      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank-feed-entry",
        headers: await buildHeader(),
        body: {
          'history_id': historyId.toString(),
          'tank_id': tankId,
          'meals': meals,
          'feed_quantity': feedQuantity,
        },
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        CustomToast.success('Feed entry updated');
        return true;
      }

      CustomToast.error('Could not update the entry');
    } catch (e) {
      CustomToast.error('Could not update the entry');
    } finally {
      isAddingTodayTankQuntity(false);
    }

    return false;
  }

  /// [silent] refreshes without raising the loading flag.
  ///
  /// The screen swaps its whole body for a shimmer while that flag is up, which
  /// throws away the scroll position — so recording feed against an old date
  /// near the bottom bounced the farmer back to the top, and they had to scroll
  /// all the way down again for the next day.
  /// A numeric field from the response, or null when absent or unusable.
  ///
  /// The API sends these at the top level on some responses and under `data`
  /// on others, so both are checked rather than assuming one shape.
  double? _numOrNull(dynamic body, String key) {
    if (body is! Map) return null;

    // `batch` first: the history endpoint puts the crop's figures there,
    // beside batch_no and is_active, so a top-level-only read found nothing
    // and every finished tank showed no FCR at all. The other two shapes stay
    // as fallbacks for the endpoints that answer flat.
    dynamic raw;
    if (body['batch'] is Map) raw = body['batch'][key];
    raw ??= body[key];
    if (raw == null && body['data'] is Map) raw = body['data'][key];
    if (raw == null) return null;

    return double.tryParse(raw.toString());
  }

  /// The day notes off a history response, keyed by Y-m-d.
  ///
  /// Sent as an object beside `data`, so an empty set arrives as `{}` rather
  /// than a list — anything else is treated as "no notes" rather than trusted.
  Map<String, String> _notesFrom(dynamic body) {
    if (body is! Map) return const {};

    final raw = body['notes'];
    if (raw is! Map) return const {};

    final out = <String, String>{};
    raw.forEach((key, value) {
      final text = '${value ?? ''}'.trim();
      if (text.isNotEmpty) out['$key'] = text;
    });

    return out;
  }

  /// Write, change or clear one day's note.
  ///
  /// An empty [note] clears it — the server deletes the row rather than storing
  /// a blank, so the marker stops showing on that day.
  Future<bool> saveDayNote({
    required String tankId,
    required String date,
    required String note,

    /// True when the caller reports the result itself — the day's Save writes
    /// meals and the note together, and two toasts stack on top of each other.
    bool silent = false,
  }) async {
    try {
      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank/day-note",
        headers: await buildHeader(),
        body: {'tank_id': tankId, 'date': date, 'note': note},
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        // Reflect it locally rather than refetching the whole history: the
        // screen is a long list of cards and a full reload would collapse the
        // day the farmer is still working in.
        final current = tankHistoryData.value;
        if (current != null) {
          final trimmed = note.trim();
          tankHistoryData.value = TankFeedHistoryResponse(
            status: current.status,
            message: current.message,
            dates: current.dates
                .map(
                  (d) => d.date == date
                      ? d.copyWith(note: trimmed.isEmpty ? null : trimmed)
                      : d,
                )
                .toList(),
            stockingDate: current.stockingDate,
            batchNo: current.batchNo,
            batchActive: current.batchActive,
            harvestQuantity: current.harvestQuantity,
            fcr: current.fcr,
            notes: {...current.notes, if (trimmed.isNotEmpty) date: trimmed}
              ..removeWhere((k, _) => k == date && trimmed.isEmpty),
          );
        }

        if (!silent) {
          CustomToast.success(
            note.trim().isEmpty ? 'Note removed' : 'Note saved',
          );
        }
        return true;
      }

      CustomToast.error('Could not save the note');
    } catch (_) {
      CustomToast.error('Could not save the note. Please try again.');
    }

    return false;
  }

  RxBool isDeletingTank = false.obs;

  /// Remove a tank — a SOFT delete on the server.
  ///
  /// Nothing is destroyed. The tank's feed and history stay, and support can
  /// put it back from the admin panel. The server refuses an active tank, so
  /// a stale screen cannot close somebody's running crop.
  ///
  /// Returns true when it was deleted.
  Future<bool> deleteTank({
    required String tankId,
    required String farmId,
  }) async {
    if (isDeletingTank.value) return false;

    try {
      isDeletingTank.value = true;

      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank/delete",
        headers: await buildHeader(),
        body: {'tank_id': tankId},
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        // The list behind this screen still holds the deleted tank.
        await getTankList(farmId, silent: true);
        CustomToast.success('Tank deleted');
        return true;
      }

      // The server's own sentence — "This tank is active. Harvest it first"
      // is the one message a farmer can act on.
      CustomToast.error(
        _serverMessage(response.body) ?? 'Could not delete the tank',
      );
    } catch (e) {
      CustomToast.error('Could not delete the tank');
    } finally {
      isDeletingTank.value = false;
    }

    return false;
  }

  Future<void> getTankHistory(String tankId, {bool silent = false}) async {
    try {
      if (!silent) isTankHistoryLoading.value = true;

      // Drop whatever the LAST tank left here.
      //
      // Only a 2xx replaces this value, so a tank the server could not answer
      // for went on showing the previous tank's dates and day count — opening
      // an unstocked Tank 3 after Tank 2 read "17 days done" and listed every
      // day back to Tank 2's stocking. Cleared up front so a failure shows
      // nothing rather than someone else's crop.
      tankHistoryData.value = null;
      final response = await postRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/tank-feed-history",
        headers: await buildHeader(),
        body: {'tank_id': tankId},
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final dataResponse = json.decode(response.body);

        // Step 1: Read data list
        List<dynamic> dataList = dataResponse["data"] ?? [];

        // Step 2: Convert each item to TankFeedHistory
        List<TankFeedHistory> historyList = dataList
            .map((item) => TankFeedHistory.fromJson(item))
            .toList();

        // Step 3: Group by feed_date
        Map<String, List<TankFeedHistory>> groupedByDate = {};

        for (var item in historyList) {
          if (!groupedByDate.containsKey(item.feedDate)) {
            groupedByDate[item.feedDate] = [];
          }
          groupedByDate[item.feedDate]!.add(item);
        }

        // Step 4: Convert map to List<TankDate>
        final notes = _notesFrom(dataResponse);

        List<TankDate> tankDates = groupedByDate.entries.map((e) {
          return TankDate(
            date: e.key,
            tankDateHistory: e.value,
            note: notes[e.key],
          );
        }).toList();

        // Step 5: Assign into Rx variable
        tankHistoryData.value = TankFeedHistoryResponse(
          status: dataResponse["status"] ?? false,
          message: dataResponse["message"] ?? "",
          dates: tankDates,
          stockingDate: dataResponse["stocking_date"]?.toString(),
          batchNo: _batchNo(dataResponse),
          batchActive: _batchActive(dataResponse),
          harvestQuantity: _numOrNull(dataResponse, 'harvest_quantity'),
          fcr: _numOrNull(dataResponse, 'fcr'),
          notes: notes,
        );
      } else if (response.statusCode == 404) {
        // The API answers 404 (not 200 with []) when a tank has no feed rows
        // yet. Leaving the value null made the screen render nothing at all —
        // just the tank name on a blank page. An empty response means
        // "loaded, nothing recorded", which the screen can show properly.
        // Still carries the stocking date, so a tank with nothing recorded
        // yet still shows a card for every day since stocking.
        final body = json.decode(response.body);
        tankHistoryData.value = TankFeedHistoryResponse(
          status: true,
          message: "No record found",
          dates: [],
          stockingDate: body["stocking_date"]?.toString(),
          batchNo: _batchNo(body),
          batchActive: _batchActive(body),
          harvestQuantity: _numOrNull(body, 'harvest_quantity'),
          fcr: _numOrNull(body, 'fcr'),
          notes: _notesFrom(body),
        );
      }
    } catch (e) {
      CustomToast.error('Failed to fetch tank history');
    } finally {
      if (!silent) isTankHistoryLoading.value = false;
    }
  }

  Rx<FeedStoreModel?> feedStoreData = Rx<FeedStoreModel?>(null);
  RxBool isFeedLoading = false.obs;
  RxBool isOverlay = false.obs;

  /// [silent] refreshes without raising the loading flag — the header card
  /// swaps to a shimmer while it is up, which flashes on an incidental refresh.
  Future<void> getFeedStore(dynamic farmId, {bool silent = false}) async {
    try {
      if (!silent) isFeedLoading(true);

      final response = await getRequest(
        endPoint: "${NetworkConfig.baseURL}/farmer/farm/feed-store/$farmId",
        headers: await buildHeader(),
      );
      if (response.statusCode == 200) {
        final data = json.decode(response.body);

        // A 200 with no "data" (the farm has no store row yet) used to throw
        // inside fromJson and land in the catch as "Something went wrong".
        // Nothing recorded is a valid answer, not an error.
        if (data is Map && data["data"] != null) {
          feedStoreData.value = FeedStoreModel.fromJson(data["data"]);
        }
      } else {
        CustomToast.error("Failed to fetch feed store");
      }
    } catch (e) {
      CustomToast.error("Something went wrong");
    } finally {
      if (!silent) isFeedLoading(false);
      // loadDummyFeedStore(farmId);
    }
  }

  void loadDummyFeedStore(int farmId) {
    feedStoreData.value = FeedStoreModel.fromJson({
      "farm_id": farmId,
      "total_feed_used": "3200",
      "feed_store": "04",
      "unit": "Kgs",
      "updated_at": "2025-02-22 11:30:00",
    });
  }

  Future<bool> updateFeedStore({
    required dynamic farmId,
    required String totalFeedUsed,
    required String feedStore,
    String lowFeedLimit = '',
  }) async {
    try {
      isOverlay(true);

      var response = await postRequest(
        endPoint:
            "${NetworkConfig.baseURL}/farmer/farm/$farmId/update-total-feed",
        headers: await buildHeader(),
        body: {
          // "total_feed_used": totalFeedUsed,
          "store": feedStore,
          if (lowFeedLimit.isNotEmpty) "low_feed_limit": lowFeedLimit,
        },
      );

      if (response.statusCode == 200) {
        CustomToast.success("Feed updated successfully");
        return true;
      } else {
        CustomToast.error("Failed to update feed");
      }
    } catch (e) {
      CustomToast.error("Something went wrong");
    } finally {
      isOverlay(false);
    }
    return false;
  }
}
