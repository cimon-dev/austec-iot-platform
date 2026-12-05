import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/app_theme.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/models/device_model.dart';
import '../../../core/services/auth_service.dart';
import '../../chat/models/conversation_item.dart';
import '../../chat/screens/chat_room_screen.dart';
import '../../chat/widgets/report_content_sheet.dart';
import '../../cskh/cskh.dart';

class NativeShopScreen extends StatefulWidget {
  final void Function(ProductItem product)? onConsultProduct;

  const NativeShopScreen({
    super.key,
    this.onConsultProduct,
  });

  @override
  State<NativeShopScreen> createState() => _NativeShopScreenState();
}

class _NativeShopScreenState extends State<NativeShopScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<ProductItem>? _backendProducts;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";
  String _selectedCategory = "Tất cả danh mục";
  String _selectedRatingFilter = "ALL";

  final List<String> _categoryOptions = [
    "Tất cả danh mục",
    "Cửa Cuốn",
    "Khóa Masaru",
    "Lưu Điện UPS",
    "Động Cơ & Bo Mạch",
    "Cảm Biến & Camera",
    "Phụ Kiện",
  ];

  String _localizedCategoryLabel(String cat) {
    switch (cat) {
      case "Tất cả danh mục":
        return AppTheme.tr("Tất cả danh mục", "All Categories");
      case "Cửa Cuốn":
        return AppTheme.tr("Cửa Cuốn", "Roller Doors");
      case "Khóa Masaru":
        return AppTheme.tr("Khóa Masaru", "Masaru Locks");
      case "Lưu Điện UPS":
        return AppTheme.tr("Lưu Điện UPS", "UPS Backup");
      case "Động Cơ & Bo Mạch":
        return AppTheme.tr("Động Cơ & Bo Mạch", "Motors & Boards");
      case "Cảm Biến & Camera":
        return AppTheme.tr("Cảm Biến & Camera", "Sensors & Cameras");
      case "Phụ Kiện":
        return AppTheme.tr("Phụ Kiện", "Accessories");
      default:
        return cat;
    }
  }

  List<Map<String, String>> get _ratingOptions => [
        {"value": "ALL", "label": AppTheme.tr("Tất cả sao", "All ratings")},
        {"value": "5", "label": AppTheme.tr("5 ★ Tuyệt đối", "5 ★ Perfect")},
        {"value": "4", "label": AppTheme.tr("Từ 4 ★ trở lên", "4 ★ & up")},
        {"value": "3", "label": AppTheme.tr("Từ 3 ★ trở lên", "3 ★ & up")},
      ];

  String _formatVnd(num amount) {
    final s = amount.toInt().toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final revIdx = s.length - i;
      buf.write(s[i]);
      if (revIdx > 1 && revIdx % 3 == 1) buf.write('.');
    }
    return '${buf.toString()} đ';
  }

  @override
  void initState() {
    super.initState();
    _fetchProductsFromBackend();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchProductsFromBackend() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final token = AuthService().token ?? '';
      final res = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/api/shop/products'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['products'] is List) {
          final List list = data['products'];
          final List<ProductItem> parsed = [];
          for (var p in list) {
            final rawCat = (p['categoryTag'] ?? p['category'] ?? '').toString();
            String catTag = "Phụ Kiện";
            if (rawCat.contains('Khóa') || rawCat == 'LOCK') {
              catTag = "Khóa Masaru";
            } else if (rawCat.contains('UPS') || rawCat.contains('Lưu Điện')) {
              catTag = "Lưu Điện UPS";
            } else if (rawCat.contains('Cảm Biến') || rawCat == 'SENSOR' || rawCat.contains('Camera') || rawCat == 'CAMERA' || rawCat.contains('AI Camera')) {
              catTag = "Cảm Biến & Camera";
            } else if (rawCat.contains('Động Cơ') || rawCat.contains('Bo Mạch') || rawCat == 'MOTOR') {
              catTag = "Động Cơ & Bo Mạch";
            } else if (rawCat.contains('Cửa') || rawCat == 'DOOR') {
              catTag = "Cửa Cuốn";
            } else if (rawCat.isNotEmpty) {
              catTag = rawCat;
            }

            final Map<String, String> specsMap = {};
            if (p['specs'] is Map) {
              (p['specs'] as Map).forEach((k, v) {
                specsMap[k.toString()] = v.toString();
              });
            }

            final List<String> hl = [];
            if (p['highlights'] is List) {
              for (var h in p['highlights']) {
                hl.add(h.toString());
              }
            }

            final subtitle = (p['subtitle'] ?? p['description'] ?? '').toString();

            parsed.add(ProductItem(
              id: p['id']?.toString() ?? '',
              name: p['name']?.toString() ?? '',
              categoryTag: catTag,
              subtitle: subtitle.isNotEmpty ? subtitle : "Sản phẩm chính hãng Austec",
              price: (p['price'] as num?)?.toInt() ?? 0,
              originalPrice: (p['originalPrice'] as num?)?.toInt(),
              rating: (p['rating'] as num?)?.toDouble() ?? 5.0,
              reviewsCount: (p['reviewsCount'] as num?)?.toInt() ?? 0,
              imagePath: p['imageUrl']?.toString() ?? 'assets/doors.png',
              highlights: hl.isNotEmpty ? hl : ["Bảo hành chính hãng 24 tháng", "Austec Smart IoT"],
              specs: specsMap.isNotEmpty ? specsMap : {"Bảo hành": "24 tháng chính hãng"},
            ));
          }

          if (mounted) {
            setState(() {
              _backendProducts = parsed;
              _isLoading = false;
            });
          }
          return;
        }
      }

      if (mounted) {
        setState(() {
          _backendProducts = [];
          _isLoading = false;
          _errorMessage = AppTheme.tr(
            "Không thể tải danh sách sản phẩm",
            "Unable to load products",
          );
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _backendProducts = [];
          _isLoading = false;
          _errorMessage = AppTheme.tr(
            "Không có kết nối mạng. Vui lòng thử lại.",
            "Connection error. Please try again.",
          );
        });
      }
    }
  }

  void _openProductDetail(ProductItem product) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ProductDetailSheet(
        product: product,
        onConsult: () {
          Navigator.of(ctx).pop();
          _handleConsult(product);
        },
        onPlaceOrder: () {
          Navigator.of(ctx).pop();
          _handlePlaceOrder(product);
        },
        onReviewUpdated: () {
          _fetchProductsFromBackend();
        },
      ),
    );
  }

  void _handleConsult(ProductItem product) {
    if (widget.onConsultProduct != null) {
      widget.onConsultProduct!(product);
    } else {
      final chatDev = ChatDeviceItem(
        isOwned: false,
        deviceName: product.name,
        modelName: product.name,
        categoryTag: product.categoryTag,
        price: product.price,
        imageUrl: product.imagePath,
        specs: product.specs,
      );
      final cskhConv = ConversationItem(
        id: 'cskh-conv-${AuthService().currentUser?.id ?? "usr-default"}',
        type: 'CSKH',
        title: AppTheme.tr('HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', 'AUSTEC TECHNICAL SUPPORT & CSKH'),
        avatarUrl: '',
        lastMessage: AppTheme.tr(
          'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.',
          'Hello! Austec technical support is ready to assist you 24/7.',
        ),
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => ChatRoomScreen(
            conversation: cskhConv,
            initialDevice: chatDev,
            initialPrompt: AppTheme.tr(
              "Xin chào CSKH Austec! Tôi cần tư vấn và báo giá chi tiết về sản phẩm ${product.name}.",
              "Hello Austec Support! I would like consultation and pricing details for ${product.name}.",
            ),
          ),
        ),
      );
    }
  }

  Future<void> _handlePlaceOrder(ProductItem product) async {
    final curUser = AuthService().currentUser;
    final nameCtrl = TextEditingController(text: curUser?.fullName ?? '');
    final phoneCtrl = TextEditingController(text: curUser?.phoneNumber ?? '');
    final addressCtrl = TextEditingController(
      text: [
        if (curUser?.address.trim().isNotEmpty == true) curUser!.address.trim(),
        if (curUser?.province.trim().isNotEmpty == true) curUser!.province.trim(),
      ].join(', '),
    );
    final noteCtrl = TextEditingController();
    int quantity = 1;
    bool isSubmitting = false;
    String? formError;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          final isDark = AppTheme.isDarkMode;
          final bgCol = AppTheme.dynamicSurface;
          final textCol = AppTheme.dynamicTextPrimary;
          final subCol = AppTheme.dynamicTextSecondary;
          final raisedCol = AppTheme.dynamicSurfaceRaised;
          final borderCol = AppTheme.dynamicCardBorder;
          final totalAmount = product.price * quantity;

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(modalCtx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(modalCtx).size.height * 0.88,
              ),
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              decoration: BoxDecoration(
                color: bgCol,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                border: Border(top: BorderSide(color: borderCol, width: 1.2)),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: subCol.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.shopping_bag_rounded, color: AppTheme.brandBlue, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              AppTheme.tr('Xác nhận thông tin đặt hàng', 'Confirm Order Details'),
                              style: TextStyle(color: textCol, fontSize: 15.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded, color: subCol, size: 20),
                            onPressed: isSubmitting ? null : () => Navigator.of(modalCtx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: raisedCol,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderCol),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    product.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    product.formattedPrice,
                                    style: const TextStyle(
                                      color: AppTheme.brandBlue,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              children: [
                                IconButton(
                                  icon: Icon(Icons.remove_circle_outline, color: subCol, size: 22),
                                  onPressed: (isSubmitting || quantity <= 1)
                                      ? null
                                      : () => setModalState(() => quantity--),
                                ),
                                Text(
                                  '$quantity',
                                  style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.bold),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline, color: AppTheme.brandBlue, size: 22),
                                  onPressed: (isSubmitting || quantity >= 99)
                                      ? null
                                      : () => setModalState(() => quantity++),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (formError != null) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: AppTheme.roseDanger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            formError!,
                            style: const TextStyle(color: AppTheme.roseDanger, fontSize: 12),
                          ),
                        ),
                      ],
                      TextField(
                        controller: nameCtrl,
                        enabled: !isSubmitting,
                        style: TextStyle(color: textCol, fontSize: 13.5),
                        decoration: InputDecoration(
                          labelText: AppTheme.tr('Họ và tên người nhận *', 'Recipient Name *'),
                          prefixIcon: const Icon(Icons.person_outline, size: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: phoneCtrl,
                        enabled: !isSubmitting,
                        keyboardType: TextInputType.phone,
                        style: TextStyle(color: textCol, fontSize: 13.5),
                        decoration: InputDecoration(
                          labelText: AppTheme.tr('Số điện thoại liên hệ *', 'Contact Phone *'),
                          prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: addressCtrl,
                        enabled: !isSubmitting,
                        style: TextStyle(color: textCol, fontSize: 13.5),
                        decoration: InputDecoration(
                          labelText: AppTheme.tr('Địa chỉ giao hàng / lắp đặt *', 'Delivery / Installation Address *'),
                          prefixIcon: const Icon(Icons.location_on_outlined, size: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        enabled: !isSubmitting,
                        maxLines: 2,
                        style: TextStyle(color: textCol, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: AppTheme.tr('Ghi chú (tùy chọn)', 'Notes (optional)'),
                          hintText: AppTheme.tr('Thời gian giao hàng, yêu cầu lắp đặt...', 'Preferred time, installation note...'),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            AppTheme.tr('Tổng tạm tính:', 'Estimated Total:'),
                            style: TextStyle(color: subCol, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            _formatVnd(totalAmount),
                            style: TextStyle(
                              color: isDark ? const Color(0xFF60A5FA) : AppTheme.brandBlue,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 46,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandBlue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: isSubmitting
                              ? null
                              : () async {
                                  final cName = nameCtrl.text.trim();
                                  final cPhone = phoneCtrl.text.trim();
                                  final cAddr = addressCtrl.text.trim();
                                  if (cName.isEmpty) {
                                    setModalState(() => formError = AppTheme.tr(
                                          'Vui lòng nhập họ tên người nhận.',
                                          'Please enter recipient name.',
                                        ));
                                    return;
                                  }
                                  if (cPhone.replaceAll(RegExp(r'\D'), '').length < 9) {
                                    setModalState(() => formError = AppTheme.tr(
                                          'Vui lòng nhập số điện thoại hợp lệ (tối thiểu 9 số).',
                                          'Please enter a valid phone number.',
                                        ));
                                    return;
                                  }
                                  if (cAddr.isEmpty) {
                                    setModalState(() => formError = AppTheme.tr(
                                          'Vui lòng nhập địa chỉ giao hàng / lắp đặt.',
                                          'Please enter delivery address.',
                                        ));
                                    return;
                                  }

                                  setModalState(() {
                                    isSubmitting = true;
                                    formError = null;
                                  });

                                  final authToken = AuthService().token ?? '';
                                  try {
                                    final res = await http.post(
                                      Uri.parse('${ApiConfig.baseUrl}/api/shop/orders'),
                                      headers: {
                                        'Content-Type': 'application/json',
                                        'Authorization': 'Bearer $authToken',
                                      },
                                      body: jsonEncode({
                                        'customerName': cName,
                                        'customerPhone': cPhone,
                                        'shippingAddress': cAddr,
                                        'totalAmount': totalAmount,
                                        'notes': noteCtrl.text.trim().isNotEmpty
                                            ? noteCtrl.text.trim()
                                            : 'Đặt mua từ ứng dụng Austec Green Technology',
                                        'items': [
                                          {
                                            'productId': product.id,
                                            'productName': product.name,
                                            'unitPrice': product.price,
                                            'quantity': quantity,
                                            'imageUrl': product.imagePath,
                                          }
                                        ]
                                      }),
                                    ).timeout(const Duration(seconds: 20));

                                    final data = res.body.isNotEmpty ? jsonDecode(res.body) : {};
                                    if (res.statusCode >= 200 &&
                                        res.statusCode < 300 &&
                                        data is Map &&
                                        data['success'] == true) {
                                      final orderId = data['order']?['id']?.toString() ?? '';
                                      if (modalCtx.mounted) Navigator.of(modalCtx).pop();
                                      if (mounted) {
                                        showDialog(
                                          context: context,
                                          builder: (dlgCtx) => AlertDialog(
                                            backgroundColor: AppTheme.dynamicSurface,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(16),
                                              side: BorderSide(color: AppTheme.dynamicCardBorder),
                                            ),
                                            title: Row(
                                              children: [
                                                const Icon(Icons.check_circle, color: AppTheme.emeraldSuccess),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    AppTheme.tr('Đặt hàng thành công', 'Order Placed'),
                                                    style: TextStyle(
                                                      color: AppTheme.dynamicTextPrimary,
                                                      fontSize: 16,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            content: Text(
                                              AppTheme.tr(
                                                'Đơn hàng mã $orderId đã được tiếp nhận. Nhân viên Austec sẽ liên hệ qua số $cPhone để xác nhận giao hàng & lắp đặt!',
                                                'Order $orderId has been received. Austec staff will contact $cPhone to confirm delivery and installation!',
                                              ),
                                              style: TextStyle(
                                                color: AppTheme.dynamicTextSecondary,
                                                fontSize: 13,
                                                height: 1.45,
                                              ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () {
                                                  Navigator.of(dlgCtx).pop();
                                                  _openMyOrdersSheet();
                                                },
                                                child: Text(
                                                  AppTheme.tr('Xem đơn của tôi', 'View My Orders'),
                                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                                ),
                                              ),
                                              ElevatedButton(
                                                onPressed: () => Navigator.of(dlgCtx).pop(),
                                                child: Text(AppTheme.tr('Đóng', 'Close')),
                                              ),
                                            ],
                                          ),
                                        );
                                      }
                                      return;
                                    }

                                    final errMsg = (data is Map ? data['error']?.toString() : null) ??
                                        AppTheme.tr(
                                          'Không thể đặt hàng. Vui lòng thử lại.',
                                          'Could not place order. Please try again.',
                                        );
                                    if (modalCtx.mounted) {
                                      setModalState(() {
                                        isSubmitting = false;
                                        formError = errMsg;
                                      });
                                    }
                                  } catch (_) {
                                    if (modalCtx.mounted) {
                                      setModalState(() {
                                        isSubmitting = false;
                                        formError = AppTheme.tr(
                                          'Mất kết nối mạng khi gửi đơn hàng. Vui lòng kiểm tra và thử lại.',
                                          'Connection lost while placing order. Please check your network and retry.',
                                        );
                                      });
                                    }
                                  }
                                },
                          child: isSubmitting
                              ? Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      AppTheme.tr('Đang gửi đơn hàng...', 'Submitting order...'),
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                    ),
                                  ],
                                )
                              : Text(
                                  AppTheme.tr('Xác nhận Đặt hàng', 'Place Order'),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openMyOrdersSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MyOrdersBottomSheet(formatVnd: _formatVnd),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final bgCol = isDark ? AppTheme.background : AppTheme.lightBackground;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    final allProducts = _backendProducts ?? [];
    final filteredProducts = allProducts.where((p) {
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final match = p.name.toLowerCase().contains(q) ||
            p.subtitle.toLowerCase().contains(q) ||
            p.categoryTag.toLowerCase().contains(q);
        if (!match) return false;
      }
      if (_selectedCategory != "Tất cả danh mục" && p.categoryTag != _selectedCategory) {
        return false;
      }
      if (_selectedRatingFilter == "5" && p.rating < 4.9) return false;
      if (_selectedRatingFilter == "4" && p.rating < 3.9) return false;
      if (_selectedRatingFilter == "3" && p.rating < 2.9) return false;
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: bgCol,
      body: SafeArea(
        child: Column(
          children: [
            // Compact Header
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: AppTheme.brandBlue.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.storefront_rounded, color: AppTheme.brandBlue, size: 17),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppTheme.tr("Gian hàng thiết bị", "Device Store"),
                            style: TextStyle(
                              color: textCol,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            AppTheme.tr(
                              "Chính hãng Austec · Bảo hành điện tử",
                              "Genuine Austec · E-Warranty",
                            ),
                            style: TextStyle(color: subTextCol, fontSize: 11),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: _openMyOrdersSheet,
                        icon: const Icon(Icons.receipt_long_rounded, size: 16, color: AppTheme.brandBlue),
                        label: Text(
                          AppTheme.tr("Đơn hàng", "Orders"),
                          style: const TextStyle(
                            color: AppTheme.brandBlue,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, color: AppTheme.brandBlue, size: 20),
                        onPressed: _fetchProductsFromBackend,
                        tooltip: AppTheme.tr("Làm mới", "Refresh"),
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        padding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Compact Search Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: AppTheme.dynamicSurfaceRaised,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.dynamicHairline),
                ),
                child: TextField(
                  controller: _searchController,
                  style: TextStyle(color: textCol, fontSize: 13),
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: AppTheme.tr("Tìm sản phẩm, thiết bị...", "Search products, devices..."),
                    hintStyle: TextStyle(color: subTextCol, fontSize: 12.5),
                    prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.brandBlue, size: 18),
                    prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.close_rounded, color: subTextCol, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = "");
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  ),
                ),
              ),
            ),

            // Compact Filter Comboboxes Row (Category & Rating)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: cardBorder),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedCategory,
                          isExpanded: true,
                          isDense: true,
                          dropdownColor: isDark ? AppTheme.surfaceDark : AppTheme.lightSurface,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.brandBlue, size: 18),
                          style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.w600),
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedCategory = val);
                          },
                          items: _categoryOptions.map((cat) {
                            return DropdownMenuItem<String>(
                              value: cat,
                              child: Text(_localizedCategoryLabel(cat), overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 5,
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: cardBorder),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedRatingFilter,
                          isExpanded: true,
                          isDense: true,
                          dropdownColor: isDark ? AppTheme.surfaceDark : AppTheme.lightSurface,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.brandBlue, size: 18),
                          style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.w600),
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedRatingFilter = val);
                          },
                          items: _ratingOptions.map((r) {
                            return DropdownMenuItem<String>(
                              value: r['value']!,
                              child: Text(r['label']!, overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Main Product Grid or Loading State
            Expanded(
              child: _isLoading
                  ? _buildLoadingState(textCol, subTextCol)
                  : _errorMessage != null && allProducts.isEmpty
                      ? _buildErrorState(textCol, subTextCol)
                      : filteredProducts.isEmpty
                          ? _buildEmptyState(textCol, subTextCol)
                          : GridView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                childAspectRatio: 0.79,
                              ),
                              itemCount: filteredProducts.length,
                              itemBuilder: (context, index) {
                                final prod = filteredProducts[index];
                                return _buildProductCard(prod);
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState(Color textCol, Color subTextCol) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.cyanAccent),
          ),
          const SizedBox(height: 14),
          Text(
            AppTheme.tr("Đang tải sản phẩm từ hệ thống...", "Loading products..."),
            style: TextStyle(color: subTextCol, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(Color textCol, Color subTextCol) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, color: subTextCol, size: 36),
            const SizedBox(height: 10),
            Text(
              _errorMessage ?? AppTheme.tr("Không thể tải danh sách sản phẩm", "Could not load products"),
              textAlign: TextAlign.center,
              style: TextStyle(color: textCol, fontSize: 13),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.brandBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _fetchProductsFromBackend,
              child: Text(AppTheme.tr("Thử lại", "Retry"), style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(Color textCol, Color subTextCol) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inventory_2_outlined, color: subTextCol, size: 36),
            const SizedBox(height: 10),
            Text(
              AppTheme.tr("Không tìm thấy sản phẩm nào phù hợp", "No matching products found"),
              style: TextStyle(color: textCol, fontSize: 13, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              AppTheme.tr("Thử đổi từ khóa hoặc bộ lọc tìm kiếm", "Try a different keyword or filter"),
              style: TextStyle(color: subTextCol, fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _searchQuery = "";
                  _selectedCategory = "Tất cả danh mục";
                  _selectedRatingFilter = "ALL";
                });
              },
              child: Text(
                AppTheme.tr("Đặt lại bộ lọc", "Reset Filters"),
                style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductCard(ProductItem product) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceGlass : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    return GestureDetector(
      onTap: () => _openProductDetail(product),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cardBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
              blurRadius: 5,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Image (gọn hơn)
            Expanded(
              child: Stack(
                children: [
                  Center(
                    child: Hero(
                      tag: product.id,
                      child: product.imagePath.startsWith("http")
                          ? Image.network(
                              product.imagePath,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Image.asset("assets/doors.png", fit: BoxFit.contain),
                            )
                          : Image.asset(product.imagePath, fit: BoxFit.contain),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.22 : 0.10),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        product.categoryTag,
                        style: TextStyle(
                          color: isDark ? const Color(0xFF93C5FD) : AppTheme.brandBlue,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),

            // Product Name
            Text(
              product.name,
              style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.w700, height: 1.2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),

            // Price & Rating Row (gộp gọn 1 dòng)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    product.formattedPrice,
                    style: const TextStyle(color: AppTheme.brandBlue, fontSize: 12.5, fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 13),
                    const SizedBox(width: 2),
                    Text(
                      product.rating.toStringAsFixed(1),
                      style: TextStyle(color: subTextCol, fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 7),

            // 2 Nút bấm cân đối, dễ bấm (height 30)
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _handleConsult(product),
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue.withValues(alpha: isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: AppTheme.brandBlue.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        AppTheme.tr("Tư vấn", "Consult"),
                        style: TextStyle(
                          color: isDark ? const Color(0xFF93C5FD) : AppTheme.brandBlue,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    onTap: () => _openProductDetail(product),
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppTheme.brandBlue,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        AppTheme.t("details"),
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated Stateful Bottom Sheet for Product Detail & Reviews
class ProductDetailSheet extends StatefulWidget {
  final ProductItem product;
  final VoidCallback onConsult;
  final VoidCallback onPlaceOrder;
  final VoidCallback onReviewUpdated;

  const ProductDetailSheet({
    super.key,
    required this.product,
    required this.onConsult,
    required this.onPlaceOrder,
    required this.onReviewUpdated,
  });

  @override
  State<ProductDetailSheet> createState() => _ProductDetailSheetState();
}

class _ProductDetailSheetState extends State<ProductDetailSheet> {
  bool _isLoadingReviews = true;
  List<ShopReviewItem> _reviews = [];
  ProductReviewStats? _stats;
  bool _canReview = false;
  String? _reviewReason;
  bool _hasReviewed = false;
  ShopReviewItem? _myReview;
  bool _isAdmin = false;

  @override
  void initState() {
    super.initState();
    _fetchReviews();
  }

  Future<void> _fetchReviews() async {
    setState(() => _isLoadingReviews = true);
    try {
      final token = AuthService().token ?? '';
      final res = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/api/shop/products/${widget.product.id}/reviews?includeHidden=true'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true) {
          final List list = data['reviews'] ?? [];
          final reviews = list.map((r) => ShopReviewItem.fromJson(r)).toList();
          final stats = data['stats'] != null ? ProductReviewStats.fromJson(data['stats']) : null;
          final myReviewJson = data['myReview'];

          if (mounted) {
            setState(() {
              _reviews = reviews;
              _stats = stats;
              _canReview = data['canReview'] == true;
              _reviewReason = data['reviewReason'];
              _hasReviewed = data['hasReviewed'] == true;
              _myReview = myReviewJson != null ? ShopReviewItem.fromJson(myReviewJson) : null;
              _isAdmin = data['isAdmin'] == true;
              _isLoadingReviews = false;
            });
          }
          return;
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isLoadingReviews = false);
    }
  }

  void _showReviewModal({ShopReviewItem? existing}) {
    int rating = existing?.rating ?? 5;
    final textController = TextEditingController(text: existing?.comment ?? "");
    bool isSubmitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setModalState) {
          final isDark = AppTheme.isDarkMode;
          final cardBg = isDark ? AppTheme.surfaceDark : AppTheme.lightSurface;
          final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
          final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;

          return Container(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 18,
              bottom: MediaQuery.of(dialogCtx).viewInsets.bottom + 20,
            ),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(top: BorderSide(color: AppTheme.cyanAccent.withValues(alpha: 0.3))),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: subTextCol.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  existing != null
                      ? AppTheme.tr("Chỉnh Sửa Nhận Xét Của Bạn", "Edit Your Review")
                      : AppTheme.tr("Đánh Giá & Nhận Xét Thiết Bị", "Rate & Review Product"),
                  style: TextStyle(color: textCol, fontSize: 15, fontWeight: FontWeight.bold),
                ),
                Text(
                  widget.product.name,
                  style: TextStyle(color: subTextCol, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 14),

                // Star Picker
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(5, (idx) {
                      final starValue = idx + 1;
                      return IconButton(
                        iconSize: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        icon: Icon(
                          starValue <= rating ? Icons.star_rounded : Icons.star_outline_rounded,
                          color: const Color(0xFFF59E0B),
                        ),
                        onPressed: () {
                          setModalState(() => rating = starValue);
                        },
                      );
                    }),
                  ),
                ),
                Center(
                  child: Text(
                    "$rating / 5 ${AppTheme.tr("sao", "stars")}",
                    style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 14),

                // Comment Text Field
                TextField(
                  controller: textController,
                  maxLines: 3,
                  style: TextStyle(color: textCol, fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: AppTheme.tr(
                      "Chia sẻ trải nghiệm vận hành thực tế của bạn...",
                      "Share your real-world experience...",
                    ),
                    hintStyle: TextStyle(color: subTextCol, fontSize: 11.5),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 16),

                // Submit Button
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: isSubmitting ? null : () => Navigator.of(dialogCtx).pop(),
                      child: Text(AppTheme.t("cancel"), style: TextStyle(color: subTextCol)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: isSubmitting
                          ? null
                          : () async {
                              final comment = textController.text.trim();
                              if (comment.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text("Vui lòng nhập nội dung nhận xét!")),
                                );
                                return;
                              }

                              setModalState(() => isSubmitting = true);
                              final token = AuthService().token ?? '';

                              try {
                                http.Response res;
                                if (existing != null) {
                                  // Update existing review
                                  res = await http.put(
                                    Uri.parse('${ApiConfig.baseUrl}/api/shop/products/${widget.product.id}/reviews/${existing.id}'),
                                    headers: {
                                      'Content-Type': 'application/json',
                                      'Authorization': 'Bearer $token',
                                    },
                                    body: jsonEncode({'rating': rating, 'comment': comment}),
                                  );
                                } else {
                                  // Create new review
                                  res = await http.post(
                                    Uri.parse('${ApiConfig.baseUrl}/api/shop/products/${widget.product.id}/reviews'),
                                    headers: {
                                      'Content-Type': 'application/json',
                                      'Authorization': 'Bearer $token',
                                    },
                                    body: jsonEncode({'rating': rating, 'comment': comment}),
                                  );
                                }

                                if (res.statusCode == 200) {
                                  final data = jsonDecode(res.body);
                                  if (data['success'] == true) {
                                    if (mounted) {
                                      Navigator.of(dialogCtx).pop();
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(data['message'] ?? "Lưu nhận xét thành công!")),
                                      );
                                      _fetchReviews();
                                      widget.onReviewUpdated();
                                    }
                                    return;
                                  }
                                } else {
                                  final data = jsonDecode(res.body);
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(data['error'] ?? "Không thể gửi nhận xét")),
                                    );
                                  }
                                }
                              } catch (e) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text("Lỗi: $e")),
                                  );
                                }
                              } finally {
                                if (dialogCtx.mounted) {
                                  setModalState(() => isSubmitting = false);
                                }
                              }
                            },
                      child: isSubmitting
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(
                              existing != null
                                  ? AppTheme.tr("Lưu Cập Nhật", "Save Update")
                                  : AppTheme.tr("Gửi Đánh Giá", "Submit Review"),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _toggleReviewVisibility(ShopReviewItem review) async {
    final token = AuthService().token ?? '';
    try {
      final res = await http.patch(
        Uri.parse('${ApiConfig.baseUrl}/api/shop/admin/reviews/${review.id}/toggle-visibility'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data['message'] ?? "Đã cập nhật trạng thái nhận xét!")),
          );
          _fetchReviews();
          widget.onReviewUpdated();
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final textCol = isDark ? Colors.white : AppTheme.lightTextPrimary;
    final subTextCol = isDark ? AppTheme.textSecondary : AppTheme.lightTextSecondary;
    final cardBg = isDark ? AppTheme.surfaceDark : AppTheme.lightSurface;
    final cardBorder = isDark ? AppTheme.cardBorder : AppTheme.lightBorder;

    final curUser = AuthService().currentUser;
    final product = widget.product;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: cardBorder, width: 1.5)),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: subTextCol.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 14),

            // Product Photo
            Center(
              child: SizedBox(
                height: 130,
                child: product.imagePath.startsWith("http")
                    ? Image.network(
                        product.imagePath,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Image.asset("assets/doors.png", fit: BoxFit.contain),
                      )
                    : Image.asset(product.imagePath, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 14),

            Text(
              product.name,
              style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(product.subtitle, style: TextStyle(color: subTextCol, fontSize: 11.5)),
            const SizedBox(height: 8),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  product.formattedPrice,
                  style: TextStyle(color: textCol, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Text(
                    product.warrantyText,
                    style: TextStyle(color: textCol, fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),
            Divider(color: cardBorder),
            const SizedBox(height: 10),

            // Highlights
            if (product.highlights.isNotEmpty) ...[
              Text(AppTheme.tr("Đặc điểm nổi bật:", "Highlights:"), style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              ...product.highlights.map(
                (h) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_outline, color: textCol, size: 14),
                      const SizedBox(width: 6),
                      Expanded(child: Text(h, style: TextStyle(color: subTextCol, fontSize: 11.5))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Specs
            if (product.specs.isNotEmpty) ...[
              Text(AppTheme.tr("Thông số kỹ thuật:", "Specifications:"), style: TextStyle(color: textCol, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              ...product.specs.entries.map(
                (entry) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(entry.key, style: TextStyle(color: subTextCol, fontSize: 11)),
                      Text(entry.value, style: TextStyle(color: textCol, fontSize: 11, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Buttons: Đặt Mua & Tư Vấn
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.shopping_bag_outlined, size: 16),
                    label: Text(AppTheme.tr("Đặt Mua Ngay", "Order Now"), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    onPressed: widget.onPlaceOrder,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                      foregroundColor: const Color(0xFFF59E0B),
                      side: const BorderSide(color: Color(0xFFF59E0B), width: 1.2),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.support_agent_rounded, size: 16),
                    label: Text(AppTheme.tr("Tư Vấn CSKH", "Consult Support"), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                    onPressed: widget.onConsult,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 20),
            Divider(color: cardBorder),
            const SizedBox(height: 14),

            // ====================================================
            // SECTION: REVIEWS & RATINGS (ĐÁNH GIÁ & BÌNH LUẬN)
            // ====================================================
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 20),
                    const SizedBox(width: 4),
                    Text(
                      _stats != null ? _stats!.averageRating.toStringAsFixed(1) : product.rating.toStringAsFixed(1),
                      style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      AppTheme.tr(
                        "(${_stats?.totalReviews ?? _reviews.length} đánh giá)",
                        "(${_stats?.totalReviews ?? _reviews.length} reviews)",
                      ),
                      style: TextStyle(color: subTextCol, fontSize: 11),
                    ),
                  ],
                ),

                // Button Write / Edit Review if eligible
                if (_canReview)
                  InkWell(
                    onTap: () => _showReviewModal(existing: _myReview),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppTheme.cyanAccent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _hasReviewed ? Icons.edit_note_rounded : Icons.rate_review_outlined,
                            size: 14,
                            color: AppTheme.cyanAccent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _hasReviewed
                                ? AppTheme.tr("Sửa nhận xét", "Edit Review")
                                : AppTheme.tr("Viết nhận xét", "Write Review"),
                            style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),

            if (!_canReview) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 14, color: subTextCol),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _reviewReason ?? AppTheme.tr(
                          "Chỉ người đã đặt mua hoặc sở hữu thiết bị mới được đánh giá.",
                          "Only verified buyers or device owners can submit a review.",
                        ),
                        style: TextStyle(color: subTextCol, fontSize: 10.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Review List
            if (_isLoadingReviews)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent),
                  ),
                ),
              )
            else if (_reviews.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    AppTheme.tr(
                      "Chưa có nhận xét nào cho thiết bị này.",
                      "No reviews yet for this product.",
                    ),
                    style: TextStyle(color: subTextCol, fontSize: 11.5),
                  ),
                ),
              )
            else
              ..._reviews.map((r) {
                final isMyReview = curUser != null && r.userId == curUser.id;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF182234) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: r.isHidden
                          ? AppTheme.roseDanger.withValues(alpha: 0.4)
                          : isMyReview
                              ? AppTheme.cyanAccent.withValues(alpha: 0.3)
                              : cardBorder,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 11,
                                backgroundColor: isMyReview ? AppTheme.cyanAccent : AppTheme.brandBlue,
                                child: Text(
                                  r.userName.isNotEmpty ? r.userName[0].toUpperCase() : 'U',
                                  style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isMyReview ? "${r.userName}${AppTheme.tr(" (Bạn)", " (You)")}" : r.userName,
                                style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(width: 4),
                              if (r.isVerifiedBuyer)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: AppTheme.emeraldSuccess.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    AppTheme.tr("✓ Đã mua", "✓ Verified"),
                                    style: const TextStyle(color: AppTheme.emeraldSuccess, fontSize: 8.5, fontWeight: FontWeight.bold),
                                  ),
                                ),
                            ],
                          ),

                          // Edit, Report, or Admin Hide actions
                          Row(
                            children: [
                              if (!isMyReview)
                                InkWell(
                                  onTap: () {
                                    ReportContentSheet.show(
                                      context,
                                      targetType: 'REVIEW',
                                      targetId: r.id,
                                      targetUserId: r.userId,
                                      title: AppTheme.tr('Báo cáo đánh giá', 'Report Review'),
                                      subtitle: r.userName,
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                    child: Row(
                                      children: [
                                        Icon(Icons.flag_outlined, size: 12.5, color: subTextCol),
                                        const SizedBox(width: 2),
                                        Text(
                                          AppTheme.tr("Báo cáo", "Report"),
                                          style: TextStyle(color: subTextCol, fontSize: 10),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (isMyReview)
                                InkWell(
                                  onTap: () => _showReviewModal(existing: r),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.edit_outlined, size: 12, color: AppTheme.cyanAccent),
                                        const SizedBox(width: 2),
                                        Text(AppTheme.tr("Sửa", "Edit"), style: const TextStyle(color: AppTheme.cyanAccent, fontSize: 10)),
                                      ],
                                    ),
                                  ),
                                ),
                              if (_isAdmin) ...[
                                const SizedBox(width: 4),
                                InkWell(
                                  onTap: () => _toggleReviewVisibility(r),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: r.isHidden
                                          ? AppTheme.emeraldSuccess.withValues(alpha: 0.15)
                                          : AppTheme.roseDanger.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      r.isHidden ? "Hiện nhận xét" : "Ẩn nhận xét",
                                      style: TextStyle(
                                        color: r.isHidden ? AppTheme.emeraldSuccess : AppTheme.roseDanger,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),

                      // Rating Stars & Date
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: List.generate(5, (starIdx) {
                              return Icon(
                                starIdx < r.rating ? Icons.star_rounded : Icons.star_outline_rounded,
                                color: const Color(0xFFF59E0B),
                                size: 13,
                              );
                            }),
                          ),
                          if (r.isHidden)
                            Text(
                              "[Đã ẩn bởi Admin]",
                              style: TextStyle(color: AppTheme.roseDanger, fontSize: 9.5, fontWeight: FontWeight.bold),
                            )
                          else if (r.createdAt.isNotEmpty)
                            Text(
                              r.createdAt.length >= 10 ? r.createdAt.substring(0, 10) : r.createdAt,
                              style: TextStyle(color: subTextCol, fontSize: 9.5),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // Comment Text
                      Text(
                        r.comment,
                        style: TextStyle(color: textCol, fontSize: 11.5, height: 1.3),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _MyOrdersBottomSheet extends StatefulWidget {
  final String Function(num amount) formatVnd;
  const _MyOrdersBottomSheet({required this.formatVnd});

  @override
  State<_MyOrdersBottomSheet> createState() => _MyOrdersBottomSheetState();
}

class _MyOrdersBottomSheetState extends State<_MyOrdersBottomSheet> {
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _orders = [];

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  Future<void> _loadOrders() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final token = AuthService().token ?? '';
      final res = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/api/shop/orders/my'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['orders'] is List) {
          if (mounted) {
            setState(() {
              _orders = (data['orders'] as List)
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              _isLoading = false;
            });
          }
          return;
        }
      }
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = AppTheme.tr('Không thể tải danh sách đơn hàng.', 'Unable to load orders.');
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = AppTheme.tr('Không có kết nối mạng.', 'Connection error.');
        });
      }
    }
  }

  (String, Color) _statusBadge(String raw) {
    switch (raw.toUpperCase()) {
      case 'CONFIRMED':
      case 'PROCESSING':
        return (AppTheme.tr('Đã xác nhận', 'Confirmed'), AppTheme.brandBlue);
      case 'SHIPPING':
      case 'SHIPPED':
        return (AppTheme.tr('Đang giao', 'Shipping'), AppTheme.cyanAccent);
      case 'COMPLETED':
      case 'DELIVERED':
        return (AppTheme.tr('Hoàn thành', 'Completed'), AppTheme.emeraldSuccess);
      case 'CANCELLED':
        return (AppTheme.tr('Đã hủy', 'Cancelled'), AppTheme.roseDanger);
      default:
        return (AppTheme.tr('Chờ xác nhận', 'Pending'), AppTheme.amberWarning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bgCol = AppTheme.dynamicSurface;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;
    final borderCol = AppTheme.dynamicCardBorder;

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: BoxDecoration(
        color: bgCol,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: borderCol, width: 1.2)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: subCol.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.receipt_long_rounded, color: AppTheme.brandBlue, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppTheme.tr('Đơn hàng của tôi', 'My Orders'),
                    style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, color: AppTheme.brandBlue, size: 20),
                  onPressed: _loadOrders,
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: subCol, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.brandBlue))
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: TextStyle(color: subCol, fontSize: 13)),
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: _loadOrders,
                                child: Text(AppTheme.tr('Thử lại', 'Retry')),
                              ),
                            ],
                          ),
                        )
                      : _orders.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shopping_bag_outlined,
                                      size: 44, color: subCol.withValues(alpha: 0.5)),
                                  const SizedBox(height: 10),
                                  Text(
                                    AppTheme.tr('Bạn chưa có đơn hàng nào', 'No orders yet'),
                                    style: TextStyle(
                                      color: textCol,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: _orders.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (_, idx) {
                                final ord = _orders[idx];
                                final badge = _statusBadge(ord['status']?.toString() ?? 'PENDING');
                                final items = (ord['items'] is List) ? ord['items'] as List : [];
                                final created = ord['createdAt']?.toString() ?? '';
                                final dateStr = created.length >= 10 ? created.substring(0, 10) : created;

                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.dynamicSurfaceRaised,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: borderCol),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              ord['id']?.toString() ?? '',
                                              style: const TextStyle(
                                                color: AppTheme.brandBlue,
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                fontFamily: 'monospace',
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: badge.$2.withValues(alpha: 0.14),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              badge.$1,
                                              style: TextStyle(
                                                color: badge.$2,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      if (items.isNotEmpty)
                                        ...items.map((it) => Padding(
                                              padding: const EdgeInsets.only(bottom: 2),
                                              child: Text(
                                                '• ${it['productName'] ?? ''} × ${it['quantity'] ?? 1}',
                                                style: TextStyle(
                                                  color: textCol,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                            )),
                                      if (ord['shippingAddress']?.toString().isNotEmpty == true)
                                        Text(
                                          '${AppTheme.tr('Địa chỉ', 'Address')}: ${ord['shippingAddress']}',
                                          style: TextStyle(color: subCol, fontSize: 11.5),
                                        ),
                                      const SizedBox(height: 6),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(dateStr, style: TextStyle(color: subCol, fontSize: 11)),
                                          Text(
                                            widget.formatVnd((ord['totalAmount'] as num?) ?? 0),
                                            style: TextStyle(
                                              color: textCol,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
