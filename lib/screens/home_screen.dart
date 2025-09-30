// =============================================================
// FILE: lib/screens/home_screen.dart
// =============================================================

import 'package:flutter/material.dart';

import 'package:change_user/widgets/sidebar.dart';
import '../candidate list/candidate_list_page.dart';
import '../jobs/job_lists.dart';
import '../quote_modules/order_matrix_page.dart';
import '../quote_modules/quote_matrix_page.dart';
import '../quote_modules/quote_tools_page.dart';
import '../widgets/top_navbar.dart';

// Siblings in /screens
import 'dashboard_page.dart';
import 'gallery_page.dart';
import 'products_page.dart';

import 'sales_matrix_page.dart';
import 'cisco_gpl_page.dart';
import 'stockList_page.dart';
import 'cost_list.dart';
import 'promotion__page.dart';
import 'job_postings_page.dart';
import 'analytics_dashboard_page.dart';
import 'login_Page.dart';

// Feature modules outside /screens
import '../crm/crm_page.dart'; // <-- working CRM
import '../products List/product_list_screen.dart';
import '../Weight list/weight_list_page.dart';
import '../Weight list/wl_api.dart';
import '../access level/access_levels_page.dart';
import '../profile/profile_page.dart';
import '../teams/teams_page.dart';

class MainScaffold extends StatefulWidget {
  const MainScaffold({super.key});

  static final GlobalKey<_MainScaffoldState> globalKey =
  GlobalKey<_MainScaffoldState>();

  @override
  State<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends State<MainScaffold> {
  String _selectedPage = 'Dashboard';
  int _selectedIndex = 0;
  int? _selectedDropdownIndex;

  void changePage(String label, int index, [int? dropdownIndex]) {
    setState(() {
      _selectedPage = label;
      _selectedIndex = index;
      _selectedDropdownIndex = dropdownIndex;
    });
  }

  Widget _getPageWidget() {
    switch (_selectedPage) {
      case 'Dashboard':
        return DashboardPage(onCardTap: changePage);

      case 'Gallery':
        return const GalleryPage();

      case 'Products':
        return const Placeholder();

      case 'Promotion':
        return const PromotionPage();

      case 'Price List':
      // Your newer product list screen
        return const ProductListScreen();

      case 'Cost List':
        return const CostListPage();

      case 'Order Matrix':
        return const OrderMatrixPage();

      case 'Quote Matrix':
        return const QuoteMatrixPage();

      case 'Quote Tools':
        return const QuoteToolsPage();

      case 'Sales Matrix':
        return const SalesMatrixPage();

      case 'CRM':
      // Use the fully implemented CRM from ../crm/
        return const CrmPage();

      case 'Cisco GPL':
        return const CiscoGplPage();

      case 'Stock List':
        return const StockListPage();

      case 'Teams':
        return const UsersPage();

      case 'Weight List':
        return WeightListPage();

    // Keep spelling to match your sidebar label exactly
      case 'Analystics dashboard':
        return const AnalyticsDashboardPage();

    // Settings
      case 'Access Level':
        return const AccessLevelsPage();
      case 'Profile':
        return const ProfileScreen();

    // Careers
      case 'Job Postings':
        return const JobListsPage();

      case 'Job Applications':
        return const CandidateListPage();

      case 'Login':
        return const LoginPage();

      default:
        return DashboardPage(onCardTap: changePage);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          SideNavbar(
            selectedIndex: _selectedIndex,
            selectedDropdownIndex: _selectedDropdownIndex,
            onSelect: changePage,
          ),
          Expanded(
            child: Column(
              children: [
                TopNavbar(onLoginPressed: () => changePage('Login', 99)),
                Expanded(child: _getPageWidget()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return MainScaffold(key: MainScaffold.globalKey);
  }
}
