import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:pixez/component/nsfw_artwork.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/illust.dart';

class ArtworkEdgeExtension extends StatelessWidget {
  const ArtworkEdgeExtension(
    this.art,
    this.index, {
    super.key,
    required this.top,
    required this.height,
  });
  final Illusts art;
  final int index;
  final bool top;
  final double height;
  static const bottomExtent = 42.0;

  @override
  Widget build(BuildContext context) {
    final url = art.metaPages.isEmpty
        ? (art.type == 'manga' ? art.managaDetailUrl : art.illustDetailUrl)
        : art.type == 'manga'
        ? art.managaDetailImageUrl(index)
        : art.illustDetailImageUrl(index);
    final previewUrl = art.metaPages.isEmpty
        ? art.imageUrls.medium
        : art.metaPages[index].imageUrls?.medium ?? art.imageUrls.medium;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: ClipRect(
            child: NsfwArtwork(
              art,
              page: index,
              child: _Reflection(
                provider: PixivProvider.url(url),
                preview: url == previewUrl
                    ? null
                    : PixivProvider.url(previewUrl),
                top: top,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Reflection extends StatefulWidget {
  const _Reflection({
    required this.provider,
    required this.preview,
    required this.top,
  });
  final ImageProvider provider;
  final ImageProvider? preview;
  final bool top;
  @override
  State<_Reflection> createState() => _ReflectionState();
}

class _ReflectionState extends State<_Reflection> {
  static final program = ui.FragmentProgram.fromAsset(
    'shaders/artwork_reflection.frag',
  );
  ui.FragmentShader? shader;
  ImageStream? stream;
  ImageInfo? frame;
  ImageStream? previewStream;
  ImageInfo? previewFrame;
  late final previewListener = ImageStreamListener((info, _) {
    if (frame != null) {
      info.dispose();
      return;
    }
    final previous = previewFrame;
    setState(() => previewFrame = info);
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
  }, onError: (_, __) {});
  late final listener = ImageStreamListener((info, _) {
    final previous = frame;
    setState(() => frame = info);
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
  }, onError: (_, __) {});
  @override
  void initState() {
    super.initState();
    program.then((p) {
      if (mounted) setState(() => shader = p.fragmentShader());
    });
  }

  void resolve() {
    final next = widget.provider.resolve(
      createLocalImageConfiguration(context),
    );
    if (next.key == stream?.key) return;
    stream?.removeListener(listener);
    frame?.dispose();
    frame = null;
    previewStream?.removeListener(previewListener);
    previewFrame?.dispose();
    previewFrame = null;
    previewStream = widget.preview?.resolve(
      createLocalImageConfiguration(context),
    );
    previewStream?.addListener(previewListener);
    stream = next..addListener(listener);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    resolve();
  }

  @override
  void didUpdateWidget(_Reflection old) {
    super.didUpdateWidget(old);
    if (old.provider != widget.provider) resolve();
  }

  @override
  void dispose() {
    stream?.removeListener(listener);
    frame?.dispose();
    previewStream?.removeListener(previewListener);
    previewFrame?.dispose();
    shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: shader == null || (frame ?? previewFrame) == null
        ? null
        : _ReflectionPainter(
            shader!,
            (frame ?? previewFrame)!.image,
            widget.top,
          ),
  );
}

class _ReflectionPainter extends CustomPainter {
  const _ReflectionPainter(this.shader, this.image, this.top);
  final ui.FragmentShader shader;
  final ui.Image image;
  final bool top;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, image.width.toDouble())
      ..setFloat(3, image.height.toDouble())
      ..setFloat(4, top ? 1 : 0)
      ..setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ReflectionPainter old) =>
      image != old.image || top != old.top || shader != old.shader;
}
