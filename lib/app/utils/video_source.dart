import 'package:youtube_player_flutter/youtube_player_flutter.dart';

/// Where a video actually lives, and therefore how it can be played.
///
/// This distinction is not cosmetic. `video_player` plays MEDIA — an MP4, an
/// HLS manifest, something that answers with bytes of video. A YouTube link is
/// a WEB PAGE: YouTube never serves a direct file URL, so handing one to
/// `VideoPlayerController.networkUrl` fetches HTML, finds no stream, and fails
/// with "The server is not correctly configured". That was the bug this class
/// exists to make impossible — the two kinds now cannot be confused, because
/// nothing reads the raw URL without first asking what it is.
///
/// Kept in one place so the card, the full-screen player and anything added
/// later all decide the same way.
class VideoSource {
  /// The URL exactly as the server gave it.
  final String url;

  /// The YouTube video id, or null when this is not a YouTube link.
  final String? youtubeId;

  const VideoSource._(this.url, this.youtubeId);

  /// Works out what [url] is.
  ///
  /// The id is extracted by the player package's own parser rather than a
  /// regex of ours, so every form YouTube publishes — youtu.be/ID,
  /// watch?v=ID, /embed/ID, /shorts/ID, with or without a ?si= tracking
  /// parameter — is recognised by the same code that will play it.
  factory VideoSource.of(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return const VideoSource._('', null);
    return VideoSource._(trimmed, YoutubePlayer.convertUrlToId(trimmed));
  }

  /// True when this must go through the YouTube player.
  bool get isYoutube => youtubeId != null;

  /// True when `video_player` can handle it: an uploaded file, or any other
  /// direct media URL.
  bool get isDirectMedia => url.isNotEmpty && youtubeId == null;

  /// A still from the video, for the card, or null when there isn't one.
  ///
  /// Only YouTube can offer this without downloading anything. A direct file
  /// has its first frame pulled by the player instead.
  String? get thumbnailUrl => youtubeId == null
      ? null
      : YoutubePlayer.getThumbnail(
          videoId: youtubeId!,
          // JPEG, not WebP: the WebP host has been unreliable, and a missing
          // thumbnail leaves the card looking broken for no gain.
          webp: false,
        );
}
