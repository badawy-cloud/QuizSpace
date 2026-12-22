import 'package:video_player/video_player.dart';

/// The options every mascot clip in the app is created with.
///
/// كوزمو في التطبيق بيتحرك بفيديوهات صامتة (كليب «الشغل» في لاعب الاختبار،
/// وكليبات الماسكوت في الرئيسية). مفيش صوت فيها، فمفيش أي سبب إن التطبيق
/// يلمس صوت الموبايل — لكن الافتراضي في video_player إنه يطلب تركيز الصوت،
/// وأول ما يطلبه أندرويد بيوقّف أي موسيقى شغالة، حتى لو من تطبيق تاني.
///
/// `mixWithOthers: true` بيخلّي البلجن على أندرويد يمرّر `handleAudioFocus =
/// false` للـ ExoPlayer (video_player_android: `!options.mixWithOthers`)، يعني
/// من غير طلب تركيز خالص: الاختبار بيفتح ساكت والموسيقى اللي في الخلفية بتكمل.
VideoPlayerOptions qsSilentVideoOptions() =>
    VideoPlayerOptions(mixWithOthers: true);
