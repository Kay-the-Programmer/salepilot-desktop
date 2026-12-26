class AppUser {
  AppUser({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.phone,
    this.currentStoreId,
    this.profilePicture,
    this.isVerified,
    this.storeStatus,
    this.subscriptionStatus,
    this.subscriptionEndsAt,
    this.subscriptionPlan,
    this.soldByToken,
  });

  final String id;
  final String name;
  final String email;
  final String role;
  final String? phone;
  final String? currentStoreId;
  final String? profilePicture;
  final bool? isVerified;
  /// Store lifecycle status (active | inactive | suspended) from the backend's
  /// stores join. A superadmin "suspend"/"deactivate" sets THIS — not the
  /// subscription status — so it drives the offline access gate.
  final String? storeStatus;
  /// Store subscription fields (from the backend's stores join). Cached so the
  /// app can decide access offline.
  final String? subscriptionStatus; // active | trialing | past_due | canceled …
  final String? subscriptionEndsAt; // ISO timestamp
  final String? subscriptionPlan;

  /// Put on each sale. A sale made offline is sent by whoever is signed in
  /// when the connection returns; this keeps it with the cashier who made it.
  final String? soldByToken;

  /// Parsed end date, or null if absent/unparseable.
  DateTime? get subscriptionEndsAtDate =>
      subscriptionEndsAt == null ? null : DateTime.tryParse(subscriptionEndsAt!);

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      role: (json['role'] ?? '').toString(),
      phone: json['phone']?.toString(),
      currentStoreId: json['currentStoreId']?.toString(),
      profilePicture: json['profilePicture']?.toString(),
      isVerified: json['isVerified'] as bool?,
      storeStatus: json['storeStatus']?.toString(),
      subscriptionStatus: json['subscriptionStatus']?.toString(),
      subscriptionEndsAt: json['subscriptionEndsAt']?.toString(),
      subscriptionPlan: json['subscriptionPlan']?.toString(),
      soldByToken: (json['soldByToken'] ?? json['sold_by_token'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        if (phone != null) 'phone': phone,
        if (currentStoreId != null) 'currentStoreId': currentStoreId,
        if (profilePicture != null) 'profilePicture': profilePicture,
        if (isVerified != null) 'isVerified': isVerified,
        if (storeStatus != null) 'storeStatus': storeStatus,
        if (subscriptionStatus != null) 'subscriptionStatus': subscriptionStatus,
        if (subscriptionEndsAt != null) 'subscriptionEndsAt': subscriptionEndsAt,
        if (subscriptionPlan != null) 'subscriptionPlan': subscriptionPlan,
        if (soldByToken != null) 'soldByToken': soldByToken,
      };

  // ---------------------------------------------------------------------------
  // Role capabilities.
  //
  // These mirror the web matrix (salepilot/utils/rbac.ts) and the backend
  // (s-back/src/auth/rbac.ts) so the three clients never disagree about what a
  // role may do. They only decide what the UI OFFERS — the server is what
  // actually enforces access, and every one of these maps to a permission it
  // checks. Deny by default: an unknown role gets nothing.
  //
  // The desktop app is deliberately the shop-floor client: it carries the till
  // and the stockroom, nothing else. Store administration (team, settings,
  // books, billing, subscriptions, reports) lives in the web app, so there is
  // no desktop equivalent to hide — see [isStoreAdmin] for the one place that
  // difference is surfaced to the user.
  // ---------------------------------------------------------------------------

  /// Signed in, but no shop yet. A superadmin, a marketplace customer and a
  /// supplier never have one of their own, so it is not asked of them.
  bool get needsStoreSetup =>
      (currentStoreId ?? '').isEmpty &&
      !const {'superadmin', 'customer', 'supplier'}.contains(role);

  /// Ring up sales at the till. `sales:perform` — admin and staff only.
  /// An inventory manager runs the stockroom and does not work the register.
  bool get canPerformSales => const {
        'admin',
        'staff',
        'superadmin',
      }.contains(role);

  /// Open the stockroom at all (read-only for staff). `inventory:read`.
  bool get canViewInventory => const {
        'admin',
        'staff',
        'superadmin',
        'inventory_manager',
      }.contains(role);

  /// Change stock: create/edit products, adjust levels, receive shipments,
  /// run stock takes. `inventory:manage` — NOT staff, who may only look.
  bool get canManageInventory => const {
        'admin',
        'superadmin',
        'inventory_manager',
      }.contains(role);

  /// Take money back out of the till. `returns:perform` — admin and staff.
  bool get canPerformReturns => const {
        'admin',
        'staff',
        'superadmin',
      }.contains(role);

  /// May this account be shown the shop's own money — revenue, profit, margin,
  /// inventory value, the whole-store dashboard?
  ///
  /// This one matters more here than on the other two clients. The web and the
  /// phone ask the server for their dashboard and get a 403 if they may not
  /// have it; THIS app computes its dashboard from the local database, and
  /// when `/reports/dashboard` refuses it falls back to those local figures
  /// without a word. So a cashier at a Windows till was shown the shop's
  /// profit and margin — not through a hole in the server, but because nothing
  /// here ever asked whether they should see it.
  ///
  /// Mirrors `canReadDashboard` in salepilot/utils/rbac.ts and
  /// `AppRoleX.canReadDashboard` in the phone app. Deny by default: an unknown
  /// role gets the scorecard, which shows only what the server grants it.
  bool get canReadDashboard => const {
        'admin',
        'superadmin',
        'inventory_manager',
      }.contains(role);

  /// Holds store-administration rights, which live in the web app. Used only to
  /// word messages ("ask your administrator" vs "open the web app"), never to
  /// unlock anything here.
  bool get isStoreAdmin => const {
        'admin',
        'superadmin',
      }.contains(role);

  /// Nothing on the shop floor for this account — a customer or supplier login,
  /// or a role this build doesn't serve.
  bool get hasDesktopAccess => canPerformSales || canViewInventory;

  /// Mirrors the roles holding `expenses:record` / `expenses:manage` in the
  /// backend RBAC matrix (s-back/src/auth/rbac.ts). Only decides whether the
  /// action is offered — the server is what actually enforces it.
  bool get canRecordExpenses => const {
        'admin',
        'staff',
        'superadmin',
      }.contains(role);
}
