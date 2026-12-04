import 'package:flutter/material.dart';
import '../../../core/constants/app_theme.dart';

class ImageAttachmentOptionsSheet extends StatelessWidget {
  final Function(String imageUrl) onImageSelected;
  const ImageAttachmentOptionsSheet({super.key, required this.onImageSelected});

  @override
  Widget build(BuildContext context) {
    final sampleImages = [
      {
        'title': 'Nan cửa bị kẹt / Lệch ray trượt',
        'desc': 'Ảnh mẫu hiện trường lỗi nan cửa cuốn',
        'url': 'assets/doors.png',
      },
      {
        'title': 'Bo mạch motor nhấp nháy đèn đỏ',
        'desc': 'Ảnh chụp đèn LED báo lỗi bo điều khiển',
        'url': 'assets/ups.png',
      },
      {
        'title': 'Khóa cửa báo lỗi nhận diện FaceID',
        'desc': 'Ảnh màn hình khóa hiển thị cảnh báo',
        'url': 'assets/smart_lock.png',
      },
    ];

    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final cardBg = AppTheme.dynamicSurfaceRaised;
    final cardBorder = AppTheme.dynamicCardBorder;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: cardBorder)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.add_photo_alternate, color: AppTheme.cyanAccent, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    "ĐÍNH KÈM ẢNH HIỆN TRƯỜNG",
                    style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              IconButton(
                icon: Icon(Icons.close, color: subCol, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Text(
            "Chọn hình ảnh mô tả hiện trường sự cố để kỹ thuật viên kiểm tra từ xa:",
            style: TextStyle(color: subCol, fontSize: 11),
          ),
          const SizedBox(height: 12),

          ...sampleImages.map((s) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                onTap: () {
                  onImageSelected(s['url']!);
                  Navigator.of(context).pop();
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.asset(
                          s['url']!,
                          width: 44,
                          height: 44,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined, size: 28),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s['title']!, style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold)),
                            Text(s['desc']!, style: const TextStyle(color: AppTheme.textMuted, fontSize: 10)),
                          ],
                        ),
                      ),
                      const Icon(Icons.add_circle_outline, color: AppTheme.cyanAccent, size: 20),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
