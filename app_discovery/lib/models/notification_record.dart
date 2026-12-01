import 'package:cloud_firestore/cloud_firestore.dart';
import 'post_model.dart';

/// A single notification record stored at `notifications/{postId}`.
///
/// The Firestore document id **is** the post id, which makes creation naturally
/// idempotent: one publication can only ever produce one record, so the same
/// post can never generate duplicate notifications.
///
/// Records are written by trusted server-side logic only (the notification
/// Worker, using the Firebase Admin SDK). Firestore rules reject client writes,
/// so the Flutter app can never forge or edit a notification.
class NotificationRecord {
  /// The post this notification refers to (also the Firestore document id).
  final String postId;
  final String title;
  final String shortDescription;
  final String? imageUrl;
  final String postType;
  final String categoryId;
  final DateTime publishedAt;
  final DateTime? createdAt;

  const NotificationRecord({
    required this.postId,
    required this.title,
    required this.shortDescription,
    this.imageUrl,
    this.postType = 'article',
    this.categoryId = '',
    required this.publishedAt,
    this.createdAt,
  });

  /// [title] guaranteed to be renderable.
  String get displayTitle {
    final value = title.trim();
    return value.isEmpty ? 'New post published' : value;
  }

  /// [shortDescription] guaranteed to be renderable.
  String get displayDescription {
    final value = shortDescription.trim();
    return value.isEmpty
        ? 'Open Boriif Tech to read the full publication.'
        : value;
  }

  factory NotificationRecord.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final storedId = (data['postId'] as String?)?.trim();
    final image = (data['imageUrl'] as String?)?.trim();
    final published = data['publishedAt'] as Timestamp?;
    final created = data['createdAt'] as Timestamp?;

    return NotificationRecord(
      postId: (storedId != null && storedId.isNotEmpty) ? storedId : doc.id,
      title: data['title'] as String? ?? '',
      shortDescription: data['shortDescription'] as String? ?? '',
      imageUrl: (image == null || image.isEmpty) ? null : image,
      postType: data['postType'] as String? ?? 'article',
      categoryId: data['categoryId'] as String? ?? '',
      publishedAt: published?.toDate() ??
          created?.toDate() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      createdAt: created?.toDate(),
    );
  }

  /// Derives a notification from a published post.
  ///
  /// Used only as a local fallback while the trusted sender (Cloudflare Worker)
  /// has not yet authored a `notifications/{postId}` record, so the Notification
  /// Center is never empty just because the backend is not deployed.
  factory NotificationRecord.fromPost(Post post) {
    final image = post.imageUrl?.trim();
    return NotificationRecord(
      postId: post.id,
      title: post.title,
      shortDescription: post.shortDescription,
      imageUrl: (image == null || image.isEmpty) ? null : image,
      postType: post.postType,
      categoryId: post.categoryId,
      publishedAt: post.publishedAt ?? post.createdAt,
      createdAt: post.createdAt,
    );
  }
}
