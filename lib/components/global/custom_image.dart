import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenbu/components/global/shimmer_placeholder.dart';

class CustomImage extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? errorWidget;
  final Map<String, String>? headers;
  final int? memCacheWidth;
  final int? memCacheHeight;

  const CustomImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.errorWidget,
    this.headers,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty) {
      return errorWidget ?? _buildDefaultErrorWidget();
    }
    final effectiveBorderRadius = borderRadius ?? BorderRadius.circular(10);
    final image = CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
      httpHeaders: headers,
      placeholder: (context, url) => ShimmerPlaceholder(
        width: width,
        height: height,
        borderRadius: borderRadius,
      ),
      errorWidget: (context, url, error) =>
          errorWidget ?? _buildDefaultErrorWidget(),
    );
    if (effectiveBorderRadius == BorderRadius.zero) {
      return image;
    }
    return ClipRRect(borderRadius: effectiveBorderRadius, child: image);
  }

  Widget _buildDefaultErrorWidget() {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(50),
        borderRadius: borderRadius ?? BorderRadius.circular(10),
      ),
      child: const Center(child: Icon(Icons.broken_image, size: 24)),
    );
  }
}
