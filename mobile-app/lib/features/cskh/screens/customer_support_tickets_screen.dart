import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/constants/app_theme.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../widgets/support_ticket_sheet.dart';

class CustomerSupportTicketItem {
  final String id;
  final String customerId;
  final String customerName;
  final String customerPhone;
  final String? customerEmail;
  final String? hardwareId;
  final String? deviceName;
  final String requestType;
  final String description;
  final List<String> images;
  final String replyChannel;
  final String status; // PENDING | PROCESSING | RESOLVED | REJECTED
  final String? adminResponse;
  final String? respondedAt;
  final String createdAt;

  CustomerSupportTicketItem({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.customerPhone,
    this.customerEmail,
    this.hardwareId,
    this.deviceName,
    required this.requestType,
    required this.description,
    this.images = const [],
    required this.replyChannel,
    required this.status,
    this.adminResponse,
    this.respondedAt,
    required this.createdAt,
  });

  factory CustomerSupportTicketItem.fromJson(Map<String, dynamic> json) {
    List<String> imgs = [];
    if (json['images'] is List) {
      imgs = List<String>.from(json['images'].map((e) => e.toString()));
    }
    return CustomerSupportTicketItem(
      id: json['id'] ?? 'REQ-0000',
      customerId: json['customerId'] ?? '',
      customerName: json['customerName'] ?? '',
      customerPhone: json['customerPhone'] ?? '',
      customerEmail: json['customerEmail'],
      hardwareId: json['hardwareId'],
      deviceName: json['deviceName'] ?? 'Austec Device',
      requestType: json['requestType'] ?? 'TECHNICAL',
      description: json['description'] ?? '',
      images: imgs,
      replyChannel: json['replyChannel'] ?? 'PUSH',
      status: json['status'] ?? 'PENDING',
      adminResponse: json['adminResponse'],
      respondedAt: json['respondedAt'],
      createdAt: json['createdAt'] ?? '',
    );
  }
}

class CustomerSupportTicketsScreen extends StatefulWidget {
  const CustomerSupportTicketsScreen({super.key});

  @override
  State<CustomerSupportTicketsScreen> createState() => _CustomerSupportTicketsScreenState();
}

class _CustomerSupportTicketsScreenState extends State<CustomerSupportTicketsScreen> {
  List<CustomerSupportTicketItem> _tickets = [];
  bool _isLoading = true;
  String? _errorMsg;
  String _filterStatus = "ALL"; // ALL | PENDING | PROCESSING | RESOLVED

  @override
  void initState() {
    super.initState();
    _fetchMyTickets();
  }

  Future<void> _fetchMyTickets() async {
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });
    final token = AuthService().token ?? '';

    try {
      final res = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/api/cskh/requests'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['requests'] is List) {
          final List list = data['requests'];
          final user = AuthService().currentUser;
          final userPhone = user?.phoneNumber.replaceAll(RegExp(r'[\s.-]'), '') ?? '';
          final userId = user?.id ?? '';

          final parsed = list
              .map((item) => CustomerSupportTicketItem.fromJson(item))
              .where((t) {
                if (userId.isEmpty && userPhone.isEmpty) return false;
                final tPhone = t.customerPhone.replaceAll(RegExp(r'[\s.-]'), '');
                return (userId.isNotEmpty && t.customerId == userId) ||
                    (userPhone.isNotEmpty && tPhone == userPhone);
              })
              .toList();

          if (mounted) {
            setState(() {
              _tickets = parsed;
              _isLoading = false;
            });
          }
          return;
        }
      }
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMsg = AppTheme.tr(
            'Không thể tải danh sách phiếu hỗ trợ (HTTP ${res.statusCode}).',
            'Unable to load support tickets (HTTP ${res.statusCode}).',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMsg = AppTheme.tr(
            'Lỗi kết nối máy chủ. Vui lòng thử lại.',
            'Server connection error. Please try again.',
          );
        });
      }
    }
  }

  void _openCreateTicket() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SupportTicketFormSheet(
        onSubmitSuccess: (_) => _fetchMyTickets(),
      ),
    );
  }

  void _openTicketDetails(CustomerSupportTicketItem ticket) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _TicketDetailSheet(ticket: ticket),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDarkMode;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;

    final filtered = _tickets.where((t) {
      if (_filterStatus == "ALL") return true;
      return t.status == _filterStatus;
    }).toList();

    return Scaffold(
      backgroundColor: AppTheme.dynamicBackground,
      appBar: AppBar(
        backgroundColor: isDark ? Colors.transparent : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: isDark
            ? null
            : const Border(
                bottom: BorderSide(color: AppTheme.lightBorder, width: 1.0),
              ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new, color: textCol, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          AppTheme.tr("Phiếu Yêu Cầu Hỗ Trợ", "Support Tickets"),
          style: TextStyle(color: textCol, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.add_circle_outline_rounded, color: AppTheme.brandBlue),
            tooltip: AppTheme.tr("Tạo phiếu mới", "New Ticket"),
            onPressed: _openCreateTicket,
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: AppTheme.cyanAccent),
            tooltip: AppTheme.tr("Làm mới", "Refresh"),
            onPressed: _fetchMyTickets,
          ),
        ],
      ),
      body: Column(
        children: [
          // Filter Chips
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip(
                    "ALL",
                    AppTheme.tr("Tất cả (${_tickets.length})", "All (${_tickets.length})"),
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip("PENDING", AppTheme.tr("Chờ tiếp nhận", "Pending")),
                  const SizedBox(width: 8),
                  _buildFilterChip("PROCESSING", AppTheme.tr("Đang xử lý", "In Progress")),
                  const SizedBox(width: 8),
                  _buildFilterChip("RESOLVED", AppTheme.tr("Đã giải quyết", "Resolved")),
                ],
              ),
            ),
          ),

          // List of Tickets
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppTheme.cyanAccent))
                : _errorMsg != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.wifi_off_rounded, size: 42, color: subCol),
                              const SizedBox(height: 10),
                              Text(
                                _errorMsg!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textCol, fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                onPressed: _fetchMyTickets,
                                child: Text(AppTheme.tr("Thử lại", "Retry")),
                              ),
                            ],
                          ),
                        ),
                      )
                    : filtered.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.assignment_outlined,
                                    size: 54,
                                    color: subCol.withValues(alpha: 0.5),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    AppTheme.tr("Chưa có phiếu yêu cầu nào", "No support tickets yet"),
                                    style: TextStyle(
                                      color: textCol,
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    AppTheme.tr(
                                      "Khi bạn gửi yêu cầu hỗ trợ, các phiếu sẽ hiển thị tại đây để bạn tiện theo dõi.",
                                      "Your submitted support tickets will appear here so you can track progress.",
                                    ),
                                    style: TextStyle(color: subCol, fontSize: 12),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 14),
                                  ElevatedButton.icon(
                                    onPressed: _openCreateTicket,
                                    icon: const Icon(Icons.add_rounded, size: 18),
                                    label: Text(AppTheme.tr("Gửi phiếu hỗ trợ", "Create Ticket")),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _fetchMyTickets,
                            color: AppTheme.cyanAccent,
                            child: ListView.separated(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (ctx, idx) {
                                final t = filtered[idx];
                                return _buildTicketCard(t, isDark, textCol);
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String val, String label) {
    final isSelected = _filterStatus == val;
    return GestureDetector(
      onTap: () => setState(() => _filterStatus = val),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.brandBlue.withValues(alpha: 0.16)
              : AppTheme.dynamicSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppTheme.brandBlue : AppTheme.dynamicCardBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? AppTheme.brandBlue : AppTheme.dynamicTextSecondary,
            fontSize: 11.5,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildTicketCard(CustomerSupportTicketItem t, bool isDark, Color textCol) {
    Color statusColor;
    String statusText;
    switch (t.status) {
      case "PROCESSING":
        statusColor = AppTheme.blueAccent;
        statusText = AppTheme.tr("ĐANG XỬ LÝ", "IN PROGRESS");
        break;
      case "RESOLVED":
        statusColor = AppTheme.emeraldSuccess;
        statusText = AppTheme.tr("ĐÃ GIẢI QUYẾT", "RESOLVED");
        break;
      case "REJECTED":
        statusColor = AppTheme.roseDanger;
        statusText = AppTheme.tr("TỪ CHỐI", "REJECTED");
        break;
      default:
        statusColor = AppTheme.amberWarning;
        statusText = AppTheme.tr("CHỜ TIẾP NHẬN", "PENDING");
    }

    String typeLabel;
    switch (t.requestType) {
      case "TECHNICAL":
        typeLabel = AppTheme.tr("SỰ CỐ KỸ THUẬT", "TECHNICAL");
        break;
      case "SETUP":
        typeLabel = AppTheme.tr("CÀI ĐẶT & THÀNH VIÊN", "SETUP");
        break;
      case "WARRANTY":
        typeLabel = AppTheme.tr("BẢO HÀNH LINH KIỆN", "WARRANTY");
        break;
      case "RENEWAL":
        typeLabel = AppTheme.tr("GIA HẠN DỊCH VỤ", "RENEWAL");
        break;
      default:
        typeLabel = AppTheme.tr("GÓP Ý DỊCH VỤ", "FEEDBACK");
    }

    return InkWell(
      onTap: () => _openTicketDetails(t),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.dynamicSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.dynamicCardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    children: [
                      Text(
                        t.id,
                        style: const TextStyle(
                          color: AppTheme.cyanAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.purpleAccent.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            typeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.purpleAccent,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    statusText,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              t.description,
              style: TextStyle(color: textCol, fontSize: 12.5, height: 1.4),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.devices, size: 13, color: AppTheme.dynamicTextMuted),
                    const SizedBox(width: 4),
                    Text(
                      t.deviceName ?? "Austec Device",
                      style: TextStyle(color: AppTheme.dynamicTextMuted, fontSize: 10.5),
                    ),
                  ],
                ),
                Text(
                  t.createdAt,
                  style: TextStyle(
                    color: AppTheme.dynamicTextMuted,
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
            if (t.adminResponse != null && t.adminResponse!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppTheme.emeraldSuccess.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.emeraldSuccess.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_outline, color: AppTheme.emeraldSuccess, size: 14),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        AppTheme.tr(
                          "Kỹ thuật viên Austec đã gửi phản hồi (Bấm để xem)",
                          "Austec Support replied (Tap to view)",
                        ),
                        style: const TextStyle(
                          color: AppTheme.emeraldSuccess,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TicketDetailSheet extends StatelessWidget {
  final CustomerSupportTicketItem ticket;
  const _TicketDetailSheet({required this.ticket});

  @override
  Widget build(BuildContext context) {
    Color statusColor;
    String statusText;
    switch (ticket.status) {
      case "PROCESSING":
        statusColor = AppTheme.blueAccent;
        statusText = AppTheme.tr("Đang xử lý", "In Progress");
        break;
      case "RESOLVED":
        statusColor = AppTheme.emeraldSuccess;
        statusText = AppTheme.tr("Đã giải quyết", "Resolved");
        break;
      case "REJECTED":
        statusColor = AppTheme.roseDanger;
        statusText = AppTheme.tr("Từ chối", "Rejected");
        break;
      default:
        statusColor = AppTheme.amberWarning;
        statusText = AppTheme.tr("Chờ tiếp nhận", "Pending");
    }

    final isDark = AppTheme.isDarkMode;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final boxBg = AppTheme.dynamicSurfaceRaised;
    final borderCol = AppTheme.dynamicCardBorder;
    final textCol = AppTheme.dynamicTextPrimary;
    final subCol = AppTheme.dynamicTextSecondary;

    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: borderCol)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        ticket.id,
                        style: const TextStyle(
                          color: AppTheme.brandBlue,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          statusText,
                          style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${AppTheme.tr('Ngày gửi', 'Submitted')}: ${ticket.createdAt}",
                    style: TextStyle(color: subCol, fontSize: 10.5),
                  ),
                ],
              ),
              IconButton(
                icon: Icon(Icons.close, color: subCol),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Divider(color: borderCol, height: 20),

          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: boxBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderCol),
                    ),
                    child: Column(
                      children: [
                        _buildRow(
                          AppTheme.tr("Thiết bị liên quan:", "Device:"),
                          ticket.deviceName ?? "Austec Device",
                          textCol,
                          subCol,
                        ),
                        if (ticket.hardwareId != null && ticket.hardwareId!.isNotEmpty)
                          _buildRow("Hardware ID:", ticket.hardwareId!, textCol, subCol),
                        _buildRow(
                          AppTheme.tr("Kênh nhận phản hồi:", "Reply Channel:"),
                          ticket.replyChannel,
                          textCol,
                          subCol,
                        ),
                        _buildRow(
                          AppTheme.tr("Người gửi:", "Submitted By:"),
                          ticket.customerName.isNotEmpty ? ticket.customerName : '-',
                          textCol,
                          subCol,
                        ),
                        _buildRow(
                          AppTheme.tr("Số điện thoại:", "Phone:"),
                          ticket.customerPhone.isNotEmpty ? ticket.customerPhone : '-',
                          textCol,
                          subCol,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  Text(
                    AppTheme.tr("NỘI DUNG YÊU CẦU CỦA BẠN", "YOUR REQUEST DETAILS"),
                    style: const TextStyle(color: AppTheme.brandBlue, fontSize: 10.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: boxBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderCol),
                    ),
                    child: Text(
                      ticket.description,
                      style: TextStyle(color: textCol, fontSize: 12.5, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (ticket.images.isNotEmpty) ...[
                    Text(
                      AppTheme.tr(
                        "HÌNH ẢNH HIỆN TRƯỜNG ĐÍNH KÈM (${ticket.images.length})",
                        "ATTACHED IMAGES (${ticket.images.length})",
                      ),
                      style: const TextStyle(color: AppTheme.brandBlue, fontSize: 10.5, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ticket.images.map((img) {
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 100,
                            height: 80,
                            color: boxBg,
                            child: Image.network(
                              img,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Icon(Icons.broken_image, color: subCol),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                  ],

                  Text(
                    AppTheme.tr("PHẢN HỒI TỪ TRUNG TÂM CSKH AUSTEC", "AUSTEC SUPPORT RESPONSE"),
                    style: const TextStyle(color: AppTheme.emeraldSuccess, fontSize: 10.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.emeraldSuccess.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.emeraldSuccess.withValues(alpha: 0.3)),
                    ),
                    child: ticket.adminResponse != null && ticket.adminResponse!.isNotEmpty
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.support_agent, color: AppTheme.emeraldSuccess, size: 16),
                                  const SizedBox(width: 6),
                                  Text(
                                    AppTheme.tr("Kỹ thuật viên CSKH Austec", "Austec Support Engineer"),
                                    style: const TextStyle(
                                      color: AppTheme.emeraldSuccess,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (ticket.respondedAt != null)
                                    Text(
                                      ticket.respondedAt!,
                                      style: TextStyle(color: subCol, fontSize: 9.5, fontFamily: 'monospace'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                ticket.adminResponse!,
                                style: TextStyle(color: textCol, fontSize: 12.5, height: 1.45),
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              const Icon(Icons.hourglass_top, color: AppTheme.amberWarning, size: 16),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  AppTheme.tr(
                                    "Kỹ thuật viên Austec đã tiếp nhận phiếu và đang xử lý. Chúng tôi sẽ phản hồi sớm nhất.",
                                    "Austec Support has received your ticket and is reviewing it. We will respond shortly.",
                                  ),
                                  style: TextStyle(color: subCol, fontSize: 11.5),
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(String label, String value, Color textCol, Color subCol) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: subCol, fontSize: 11.5)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(color: textCol, fontSize: 11.5, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
