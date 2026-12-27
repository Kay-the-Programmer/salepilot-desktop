// GENERATED FILE — do not edit.
// Source: salepilot/docs/user-guide/ (run `npm run guide:build`)
//
// The user guide as SalePilot for Windows sees it. Articles that do not apply
// to this app are not here at all, so nothing in it can tell a reader to
// tap something this app does not have.

/// One paragraph, list, numbered procedure or callout.
///
/// [type] is one of 'p', 'steps', 'bullets', 'note', 'tip', 'warn'. Text may
/// contain `**bold**`, which the guide screen renders.
class GuideBlock {
  const GuideBlock(this.type, {this.text, this.items = const <String>[]});

  final String type;
  final String? text;
  final List<String> items;
}

/// One answer to one question.
class GuideArticle {
  const GuideArticle({
    required this.id,
    required this.title,
    required this.summary,
    required this.keywords,
    required this.blocks,
  });

  final String id;
  final String title;
  final String summary;
  final List<String> keywords;
  final List<GuideBlock> blocks;

  /// Everything searchable about this article, lowercased once.
  String get haystack => [
        title,
        summary,
        keywords.join(" "),
        for (final b in blocks) ...[b.text ?? "", ...b.items],
      ].join(" ").toLowerCase();
}

/// A chapter.
class GuideSection {
  const GuideSection({
    required this.id,
    required this.title,
    required this.icon,
    required this.summary,
    required this.articles,
  });

  final String id;
  final String title;

  /// Semantic icon key; the guide screen maps it to an icon.
  final String icon;
  final String summary;
  final List<GuideArticle> articles;
}

const List<GuideSection> kGuideSections = <GuideSection>[
  GuideSection(
    id: 'start',
    title: 'Start here',
    icon: 'start',
    summary: 'What SalePilot is, how to get your shop set up, and how to find your way around.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'what-is-salepilot',
        title: 'What SalePilot is',
        summary: 'A till, a stockroom and a set of books for your shop, on whatever device you have.',
        keywords: <String>['intro', 'overview', 'start', 'about'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'SalePilot runs the everyday work of a shop. You ring up sales on the till, it takes the items out of your stock as you sell them, it remembers who your customers are and what they owe you, and it keeps a record of the money so that at the end of the week you can see what you actually made.'),
          GuideBlock('p', text: 'Everything is one shop\'s worth of information, shared by every device you sign in on. A sale rung up on the Windows till shows in the reports on your phone. A product you add on your phone appears at the counter. You do not copy anything between them.'),
          GuideBlock('bullets', items: <String>['**The web app** runs in a browser on any computer or phone, and holds every part of SalePilot.', '**SalePilot for Windows** is the counter till: selling, refunds, receipts, printers and stock. It is built to keep working when the internet does not.', '**SalePilot for Android** is the till and the stockroom in your pocket, plus your reports.']),
          GuideBlock('note', text: 'Whichever one you are reading this in, this guide only describes the things **this** app can do. The last chapter says where to go for the rest.'),
        ],
      ),
      GuideArticle(
        id: 'find-your-way',
        title: 'Find your way around',
        summary: 'A few places for everyday work, one Owner section for the rest, and more that appears as your shop grows.',
        keywords: <String>['menu', 'launcher', 'apps', 'navigation', 'where', 'find', 'owner', 'settings', 'hidden', 'missing'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Tap **Menu** to see where you can go. The list is short on purpose: the places a shop works in every day, then an **Owner** section for everything you set up once.'),
          GuideBlock('bullets', items: <String>['**Till** — sell and take payment. **Quotes & invoices** live here too.', '**Stock** — what you have and what is running low. **Buy stock** (suppliers and orders) lives here.', '**Reports** — how the shop is doing. Record **Spent money** here. Once you are selling, a **Things to look at** card lists what needs you.', '**Customers** and **Books** — these appear when your shop needs them (see below).', '**Owner** — settings, staff, your plan, your shops, the activity log, help and feedback.']),
          GuideBlock('p', text: '**Something missing?** A new shop starts with Till, Stock and Reports. **Customers** appears once you save your first customer at the till, and **Books** after two weeks of selling. To see everything straight away, tap **Show them now** at the bottom of the menu. Searching the menu always finds every part of SalePilot.'),
        ],
      ),
      GuideArticle(
        id: 'signing-in',
        title: 'Signing in',
        summary: 'Your email and password, or your Google account.',
        keywords: <String>['login', 'sign in', 'password', 'google'],
        blocks: <GuideBlock>[
          GuideBlock('steps', items: <String>['Type the email address you signed up with and your password, then choose **Sign in**.', 'If you signed up with Google, choose **Continue with Google** instead and pick that account.']),
          GuideBlock('p', text: 'Forgotten the password? Choose **Forgot password**, type your email address, and SalePilot sends you a link to set a new one. The link works once and expires, so use it when you are ready to type a new password.'),
          GuideBlock('p', text: 'If the password is right but it still refuses you, read the message carefully. There are only a few reasons it says no: the email address has not been confirmed yet, the shop\'s subscription has lapsed, or an owner has turned your login off.'),
          GuideBlock('note', text: 'Staff logins are created by the shop\'s owner, not by signing up. If you are staff, ask the owner to add you and they will give you your email and first password.'),
        ],
      ),
      GuideArticle(
        id: 'getting-around-desktop',
        title: 'Finding your way around',
        summary: 'The sidebar holds the main places; the till has its own menu.',
        keywords: <String>['navigation', 'menu', 'screens'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'This app opens on the till, because that is what it is for. The catalogue of what you sell fills the screen, and the sale you are building sits down the right-hand side.'),
          GuideBlock('p', text: 'The sidebar on the left takes you between the main places. You see the ones your role uses:'),
          GuideBlock('bullets', items: <String>['**Till** — sell. At the top of it, **Collect** takes money customers owe and **History** shows past sales.', '**Stock** — products, stock levels, deliveries and stock takes.', '**Reports** — how the shop is doing. Cashiers see **My figures** instead.', '**Customers** — who they are, and who owes you.', '**More** — stock take, settings, this guide and signing out.']),
          GuideBlock('p', text: 'Your initial in the top right corner of the till opens the till\'s own menu: **Cash drawer**, **Process return**, **Exchange items**, **Record expense**, **Receipt options**, **Receipt printer**, **Table codes & offers**, **Sync diagnostics** and **Keyboard shortcuts**.'),
          GuideBlock('tip', text: 'The refresh button at the top of the till pulls down the latest products and prices. Point at it to see when they were last updated.'),
        ],
      ),
      GuideArticle(
        id: 'trial-and-plan',
        title: 'Your free trial, and what happens after it',
        summary: 'Everything is unlocked while you try it. Then you choose a plan.',
        keywords: <String>['trial', 'plan', 'subscription', 'pay', 'expired'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A new shop starts on a free trial with every feature switched on, so you can see the whole thing before deciding what you need. Nothing is charged and no card is held.'),
          GuideBlock('p', text: 'As the trial nears its end you will see a banner at the top of the screen counting the days left, and the owner can choose a plan in the web app or on Android.'),
          GuideBlock('p', text: 'When the trial ends you pay for one of three plans. There is also a short grace period after a payment is due, so a till never dies in the middle of a trading day over a payment that has not cleared yet.'),
          GuideBlock('warn', text: 'If payment is not made after the grace period, the shop is locked: the till will not take a sale, because the server refuses every request. Paying unlocks it immediately, with nothing lost.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'till',
    title: 'Selling at the till',
    icon: 'till',
    summary: 'Ring up a sale, take payment, give a receipt, and handle the awkward ones.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'ring-up-a-sale',
        title: 'Ring up a sale',
        summary: 'Pick the items, choose Charge, tap how they paid. Done.',
        keywords: <String>['sale', 'sell', 'checkout', 'pay', 'charge', 'cash'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'This is the one thing you will do a thousand times, so it is built to be as few taps as possible.'),
          GuideBlock('steps', items: <String>['Find the item. Either click it in the catalogue, type part of its name or its barcode in the search box, or scan it.', 'It appears in the cart on the right. Use the **+** and **−** on a line to change how many.', 'When the basket is right, click **Charge** (or press **Ctrl + Enter**).', 'Choose how they paid. For cash, type what they handed over and the change is worked out for you.', 'The sale is done. Stock comes down, the money is recorded, and the receipt appears or prints.']),
          GuideBlock('tip', text: 'You do not have to finish a sale to start another. **Hold** parks it and clears the till for the next customer.'),
          GuideBlock('note', text: 'If an item has run out, SalePilot says so rather than letting you sell stock you do not have. You can still sell it if your shop\'s settings allow selling into negative stock.'),
        ],
      ),
      GuideArticle(
        id: 'scan-barcode',
        title: 'Scan a barcode',
        summary: 'A scanner, or the camera on your phone.',
        keywords: <String>['barcode', 'scan', 'scanner', 'camera'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A barcode scanner is the fastest way to build a sale, and SalePilot works with the ordinary cheap kind.'),
          GuideBlock('p', text: '**A plug-in or Bluetooth scanner.** It behaves like a keyboard: it types the code and presses Enter. You do not set anything up — just make sure your cursor is not inside a text box, point it at the barcode, and the item drops into the sale. To test it or change how it behaves, open the till menu and choose **Barcode Scanner**.'),
          GuideBlock('p', text: 'If a code matches nothing, SalePilot tells you instead of quietly doing nothing, and offers to add that product there and then — the barcode is carried over, so you do not type it twice.'),
          GuideBlock('tip', text: 'A barcode belongs to the product, not the sale. Put it on the product once in **Inventory** and every till in the shop knows it.'),
        ],
      ),
      GuideArticle(
        id: 'discounts',
        title: 'Give a discount',
        summary: 'An amount off or a percentage off, with a manager\'s approval if it is a big one.',
        keywords: <String>['discount', 'off', 'reduce', 'price', 'approval', 'override'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'The discount box sits just above the total on the sale. Switch between **%** and an amount, then type the number.'),
          GuideBlock('p', text: 'Your shop can set a limit on how much a cashier may take off without asking. If the discount goes past that limit, SalePilot asks for a manager\'s approval before any money is taken:'),
          GuideBlock('steps', items: <String>['Type the discount. A manager approval box appears.', 'A manager types their PIN (not their password).', 'The sale carries on, and the approval is recorded against it.']),
          GuideBlock('note', text: 'Each approval is good for that one sale only, and it is written into the activity log with the manager\'s name. Nobody can approve their own discount quietly.'),
          GuideBlock('warn', text: 'A discount reduces what you earn, not what the goods cost you. A lot of small discounts is one of the commonest reasons a shop is busy and still not making money — the sales reports show the discount total so you can see it.'),
        ],
      ),
      GuideArticle(
        id: 'customer-on-sale',
        title: 'Put a customer on the sale',
        summary: 'A name and a phone number, saved as you ring it up.',
        keywords: <String>['customer', 'phone', 'number', 'name', 'loyalty', 'account'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'You do not need a customer to take money. But adding one is what turns a till into something that can chase what you are owed, send a receipt, or reward a regular.'),
          GuideBlock('steps', items: <String>['Choose the **Customer** button on the cart.', 'Start typing a phone number or a name. An existing customer appears in the list — pick them.', 'For somebody new, type the name and the number and save. They are added to your customer list.']),
          GuideBlock('note', text: 'A phone number is matched on its last nine digits, so 0977 123 456 and +260 977 123 456 find the same person. You do not have to type it the same way every time.'),
          GuideBlock('tip', text: 'Getting a phone number at the counter is the single most valuable habit you can build. It is what later lets you send a receipt, a statement or an offer.'),
        ],
      ),
      GuideArticle(
        id: 'payment-methods',
        title: 'Cash, mobile money, card and split payments',
        summary: 'How the tender tiles work, and what to do when one payment is not enough.',
        keywords: <String>['cash', 'mobile money', 'momo', 'airtel', 'mtn', 'card', 'split', 'tender', 'change'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'The tiles on the payment screen are the ways your shop takes money. The owner chooses which ones appear in the shop\'s settings.'),
          GuideBlock('p', text: '**Cash.** Tap **Exact** when they give the exact amount. Otherwise tap the note they handed over, or type the amount, and the change to give back is shown in large type.'),
          GuideBlock('p', text: '**Mobile money.** Choose the method, and if your shop is set up for it you can send a payment prompt to the customer\'s phone and wait for it to be confirmed. There are optional boxes for the transaction ID from the confirmation SMS and the payer\'s number, which make a disputed payment much easier to trace later.'),
          GuideBlock('p', text: '**Card.** Record the sale as paid by card. The machine itself is separate — SalePilot records what was taken, it does not swipe the card.'),
          GuideBlock('p', text: '**More than one method on one sale.** Take the first payment for part of the total; the rest stays owing on the sale and you take a second payment against it. A sale that is not fully paid shows as partly paid in sales history.'),
          GuideBlock('note', text: 'Every payment is recorded with the method, so your reports can tell you how much of your week came through mobile money and how much was cash in the drawer.'),
        ],
      ),
      GuideArticle(
        id: 'sell-on-credit',
        title: 'Let a customer pay later',
        summary: 'Put the sale on their account and collect it afterwards.',
        keywords: <String>['credit', 'account', 'owe', 'later', 'debt', 'receivable'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'For a regular you trust — a contractor, a school, a nearby lodge — you can hand over the goods and bill them. The sale is complete, the stock leaves, and the amount sits on that customer\'s account as money owed to you.'),
          GuideBlock('steps', items: <String>['Put the customer on the sale. You cannot sell on credit to nobody.', 'Choose **Charge**, then the pay later or account option.', 'Choose the day they will pay: 7, 14 or 30 days, or a date of your own. The sale cannot be saved on credit without one.', 'The sale completes and their balance goes up by the amount.']),
          GuideBlock('p', text: 'Every morning something is due or overdue, SalePilot puts a notification in your shop saying how much to collect and who to start with. To message the customers themselves, turn on **Debt reminders** under **Customers**, **Follow-ups** in the web app.'),
          GuideBlock('p', text: 'To collect it, choose **Collect** at the top of the till. Whoever should have paid first is on top.'),
          GuideBlock('warn', text: 'Money owed to you is not money you have. Check what customers owe regularly, in the web app, so revenue on paper does not quietly become a debt nobody chases.'),
        ],
      ),
      GuideArticle(
        id: 'hold-a-sale',
        title: 'Hold a sale and come back to it',
        summary: 'Park a basket, serve somebody else, pick it up again.',
        keywords: <String>['hold', 'park', 'later', 'queue', 'suspend'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A customer goes back for one more thing and there are three people behind them. Hold the sale instead of making everyone wait.'),
          GuideBlock('steps', items: <String>['Choose **Hold** (or press **Ctrl + H**). The cart clears and the basket is kept.', 'Serve the next customer normally.', 'To bring it back, open **Held sales** at the top of the till and choose **Resume**.']),
          GuideBlock('note', text: 'A held sale lives on the device that held it and nothing has been sold yet — no stock has moved and no money is recorded. It is a basket, not a sale.'),
          GuideBlock('p', text: 'A restaurant or bar should use open bills instead of holding sales. A bill has a name, lives on the server, and anybody can add to it or settle it.'),
        ],
      ),
      GuideArticle(
        id: 'refunds',
        title: 'Give money back',
        summary: 'Refund a whole sale or part of one, from the original receipt.',
        keywords: <String>['refund', 'return', 'money back', 'reverse', 'credit note'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A refund always starts from the sale it came from. That is what keeps your stock and your takings honest: SalePilot knows what was sold, at what price, with what tax, and puts exactly that back.'),
          GuideBlock('steps', items: <String>['Open **Process return** from the menu behind your initial.', 'Find the original sale.', 'Tick the lines coming back and how many of each. Untick **Put back in stock** for anything you cannot sell again.', 'Say how the money is going back.', 'Choose **Refund**. It is recorded against the original sale.']),
          GuideBlock('note', text: 'The refund is worked out on the server from the original sale, not from today\'s prices. If the item has gone up since, the customer still gets back what they paid.'),
          GuideBlock('p', text: 'Your shop can require a manager\'s approval for refunds. If so, a manager types their PIN before the money moves, and their name is recorded against it.'),
          GuideBlock('warn', text: 'Only refund goods you have actually taken back, unless you mean to write them off. The stock goes back on the shelf in SalePilot\'s eyes the moment you confirm.'),
        ],
      ),
      GuideArticle(
        id: 'exchange',
        title: 'Swap goods for other goods',
        summary: 'An exchange is a return and a sale in one go.',
        keywords: <String>['exchange', 'swap', 'replace', 'different size'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Someone brings back a shirt and wants a different size. That is two things at once: the first shirt comes back, the second one goes out, and only the difference in price changes hands.'),
          GuideBlock('steps', items: <String>['Open **Exchange items** from the menu behind your initial.', 'Find the original sale and tick what is coming back.', 'Add what they are taking instead.', 'SalePilot shows the difference. If they owe more, take it as a normal payment; if you owe them, hand it back.']),
          GuideBlock('note', text: 'Doing it this way keeps both halves on the record. Simply handing over a different shirt would leave your stock wrong on two products at once.'),
        ],
      ),
      GuideArticle(
        id: 'take-payment-on-account',
        title: 'Take a payment against an invoice or an account',
        summary: 'Money coming in that is not a sale.',
        keywords: <String>['payment', 'settle', 'invoice', 'account', 'owing', 'collect'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'When a customer comes in to pay off what they owe, that is not a new sale — nothing leaves the shop. Record it as a payment.'),
          GuideBlock('steps', items: <String>['On the web, open **Collect** at the top of the till. On Windows it is in the same place. On Android, open the unpaid sale from the sales history.', 'Find the customer. What they owe and when it was due are shown.', 'Type what they are paying and choose how they paid.', 'Confirm. Their balance comes down and the money is recorded as received today.']),
          GuideBlock('tip', text: 'Take part payments as they come. A customer who pays K200 off a K900 balance should be recorded today, not when the rest arrives.'),
        ],
      ),
      GuideArticle(
        id: 'receipts',
        title: 'Receipts: print, send and reprint',
        summary: 'Paper, WhatsApp, or nothing at all.',
        keywords: <String>['receipt', 'print', 'whatsapp', 'reprint', 'copy', 'pdf'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'After a sale, the receipt screen offers every way of handing it over:'),
          GuideBlock('bullets', items: <String>['**Print** it to a receipt printer.', '**WhatsApp** it to the customer\'s number, if you put one on the sale.', '**Save as PDF** or share it, which suits a customer who wants it by email.', 'Or close it, if they do not want one.']),
          GuideBlock('p', text: 'The receipt carries your shop name, address, phone and TPIN from the shop\'s settings, the cashier who served them, the items with tax shown, and the payment method.'),
          GuideBlock('p', text: '**To change what happens automatically** after each sale, open **Settings** under **More**, or **Receipt options** from the menu behind your initial — print every time without asking, show the receipt dialog, or neither.'),
          GuideBlock('p', text: '**To give somebody a second copy**, choose **History** at the top of the till, find the sale and print it again.'),
        ],
      ),
      GuideArticle(
        id: 'receipt-printer',
        title: 'Set up a receipt printer',
        summary: 'Connect a thermal printer over Bluetooth or a cable, and test it.',
        keywords: <String>['printer', 'thermal', 'bluetooth', 'usb', 'com port', '58mm', '80mm', 'escpos'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'SalePilot prints to the ordinary thermal receipt printers sold everywhere — the 58mm and 80mm kind that speak ESC/POS.'),
          GuideBlock('steps', items: <String>['Open **Receipt printer** from the menu behind your initial, or from **Settings** under **More**.', 'Choose how the printer is connected: **USB**, **Windows** for one already set up on the computer, **Bluetooth**, or **Network**.', 'Pick the printer from the list.', 'Set the paper width to match your roll: 58mm or 80mm.', 'Choose **Test print**. If a slip comes out, you are done.']),
          GuideBlock('note', text: 'Printer settings belong to the device, not the shop. Each till sets up its own printer, which is what you want — they are different machines in different places.'),
        ],
      ),
      GuideArticle(
        id: 'keyboard-shortcuts',
        title: 'Keyboard shortcuts',
        summary: 'The keys that save the most time at a busy counter.',
        keywords: <String>['keyboard', 'shortcut', 'keys', 'fast', 'ctrl', 'f1'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A keyboard is faster than a mouse once your hands know where things are. These work anywhere on the till screen:'),
          GuideBlock('bullets', items: <String>['**Ctrl + Enter** — charge the current sale.', '**Ctrl + H** — hold the current sale.', '**Ctrl + L** — clear the cart.', '**F1** — open sync diagnostics.', '**F2** to **F5** — choose the first four payment methods your shop takes.']),
          GuideBlock('note', text: 'A plug-in or Bluetooth scanner works everywhere except inside a text box, because inside a box its keystrokes are just typing. Click away from the search field if a scan does not register.'),
          GuideBlock('p', text: 'The same list is in the app under **Keyboard shortcuts** in the menu behind your initial.'),
        ],
      ),
      GuideArticle(
        id: 'offline',
        title: 'Selling when the internet is down',
        summary: 'Keep trading. It catches up by itself.',
        keywords: <String>['offline', 'internet', 'network', 'sync', 'queue', 'data', 'down'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A till that stops when the network does is useless, so SalePilot does not stop. Your products and prices are kept on the device, and a sale rung up with no connection is saved there and sent the moment the connection comes back.'),
          GuideBlock('p', text: 'While you are offline, the sync indicator changes and tells you how many things are waiting. Keep selling.'),
          GuideBlock('bullets', items: <String>['**Works offline:** ringing up sales, taking cash, printing receipts, looking up products and prices, holding sales, recording expenses.', '**Needs a connection:** anything shared between people and devices as it happens — opening or settling a table bill, taking a room booking, a mobile-money prompt, loading a report, or adding a staff login.']),
          GuideBlock('p', text: 'You can see exactly what is waiting in **Sync diagnostics** in the menu behind your initial, including anything that failed and why.'),
          GuideBlock('warn', text: 'Do not uninstall the app or clear its data while the indicator says there is still something waiting. That queue is on the device, and only the device can send it.'),
          GuideBlock('note', text: 'Every queued sale carries its own identity, so if it is sent twice — a flaky connection, a retry — the server still records exactly one sale. You cannot double up your takings this way.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'stock',
    title: 'Products and stock',
    icon: 'stock',
    summary: 'What you sell, what it costs you, how many you have, and what is running low.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'add-product',
        title: 'Add a product',
        summary: 'A name, a selling price, a cost price. Everything else is optional.',
        keywords: <String>['product', 'add', 'new', 'item', 'create', 'price'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A product is anything you sell: a bag of mealie meal, an hour of labour, a room for the night. SalePilot needs very little to get started — you can fill in the rest later.'),
          GuideBlock('steps', items: <String>['Open **Stock** in the sidebar and choose **New product**.', 'Type the **name** as you would say it to a customer.', 'Choose a **category**.', 'Put in the cost price — what you pay for one — and the selling price.', 'Put in how many you have now, and save.']),
          GuideBlock('tip', text: 'The cost price is the one people skip, and it is the most valuable field in the whole app. Without it, SalePilot can tell you your takings but not your profit.'),
        ],
      ),
      GuideArticle(
        id: 'prices-and-margin',
        title: 'Prices, cost and profit',
        summary: 'Why two prices, and what the margin figure is telling you.',
        keywords: <String>['price', 'cost', 'margin', 'profit', 'markup'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Every product has two prices, and they do two different jobs.'),
          GuideBlock('bullets', items: <String>['**Cost price** — what one costs you to buy or make. It never appears on a receipt and customers never see it.', '**Selling price** — what you charge. This is what appears on the till.']),
          GuideBlock('p', text: 'The difference between them is your profit on one unit. Shown as a percentage of the selling price, that is your margin. A tin that costs you K8 and sells for K10 gives you K2, which is a 20% margin.'),
          GuideBlock('p', text: 'SalePilot uses the cost price to work out the true profit on every sale and on every report. That is the difference between knowing you took K40,000 last month and knowing you made K7,000.'),
          GuideBlock('warn', text: 'When your supplier puts their price up, change the cost price. If you leave it at the old figure, every report will tell you that you are making more than you are.'),
        ],
      ),
      GuideArticle(
        id: 'barcodes',
        title: 'Barcodes',
        summary: 'Put the code on the product once, and every till knows it.',
        keywords: <String>['barcode', 'sku', 'code', 'scan', 'label'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A barcode belongs to the product. Record it once and any till in the shop can scan it.'),
          GuideBlock('steps', items: <String>['Open the product.', 'Find the barcode field.', 'Either type the number printed under the bars, or scan the item.', 'Save.']),
          GuideBlock('p', text: 'For goods that come with a printed barcode, use the manufacturer\'s code. For loose goods you pack yourself, any code you invent is fine as long as you use it consistently and no two products share one.'),
          GuideBlock('tip', text: 'If you scan something at the till that SalePilot does not know, it offers to create the product with that barcode already filled in. That is the quickest way to load a new line while you are standing at the counter.'),
        ],
      ),
      GuideArticle(
        id: 'categories',
        title: 'Categories',
        summary: 'Group what you sell so the till and the reports make sense.',
        keywords: <String>['category', 'group', 'department', 'section'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Categories do two jobs: they group the buttons on the till so a cashier can find things, and they group your reports so you can see which part of the shop is earning.'),
          GuideBlock('p', text: 'Keep them broad and few. Drinks, Groceries, Household, Airtime — not fourteen categories with two products in each.'),
          GuideBlock('steps', items: <String>['Open the categories screen from **Inventory**.', 'Add a category and give it a name.', 'Save, then choose it on each product that belongs in it.']),
        ],
      ),
      GuideArticle(
        id: 'receive-stock',
        title: 'Add stock when a delivery arrives',
        summary: 'Put in what came, and at what cost.',
        keywords: <String>['stock', 'delivery', 'receive', 'add stock', 'goods in', 'restock'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Every time goods come in, stock has to go up. There are two ways, and which one you use depends on whether you ordered it through SalePilot.'),
          GuideBlock('p', text: '**If you raised a purchase order**, receive the order instead — see the chapter on buying stock. That way the bill and the stock match up by themselves.'),
          GuideBlock('p', text: '**If you just bought it**, add the stock directly:'),
          GuideBlock('steps', items: <String>['Open **Stock** and choose **Receive stock** at the top, then pick the product. You can also use the menu at the end of its row.', 'Type how many cartons arrived and how many are in each. SalePilot works out the total. For loose items, leave one per carton.', 'Put in the carton price if it changed.', 'Save. Stock goes up and the movement is recorded with your name on it.']),
          GuideBlock('tip', text: 'Do it as the delivery is unpacked, not at the end of the week. Stock figures are only as good as the last time somebody told the truth to the app.'),
        ],
      ),
      GuideArticle(
        id: 'adjust-stock',
        title: 'Correct stock, or write something off',
        summary: 'Breakages, theft, expiry and plain mistakes.',
        keywords: <String>['adjust', 'write off', 'damage', 'expired', 'shrinkage', 'loss', 'correct'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Stock goes missing for honest reasons — a bottle breaks, milk goes off, something walks out of the door. Record it, because a stock figure you know is wrong is worse than no stock figure at all.'),
          GuideBlock('steps', items: <String>['Open **Stock**, find the product and choose **Adjust stock** from the menu at the end of its row.', 'Choose **Set the count** to type what is really there, or **Add or take away** to type the change.', 'Choose the reason: damage, expiry, loss, or a correction.', 'Save.']),
          GuideBlock('p', text: 'Each adjustment is kept with its reason, the date and who did it, and you can see the whole history on the product. That history is how you notice that one line keeps going missing.'),
          GuideBlock('warn', text: 'Do not fix a wrong stock figure by selling the difference on the till. That records takings you never had and tax you never charged. Use an adjustment.'),
        ],
      ),
      GuideArticle(
        id: 'stock-take',
        title: 'Count your stock (a stock take)',
        summary: 'Count the shelves, then let SalePilot correct itself to match.',
        keywords: <String>['stock take', 'count', 'audit', 'variance', 'physical'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'However careful you are, the number in the app drifts away from the number on the shelf. A stock take brings them back together.'),
          GuideBlock('steps', items: <String>['Choose **More** in the sidebar, then **Stock take**, and choose **Start counting**.', 'Go round the shop and type what you actually count for each product. Press **Enter** to move to the next one.', 'Leave anything you have not counted blank. **Not counted yet** shows what is left.', 'Choose **Finish stock take**. SalePilot shows you each difference, then sets your stock to the counted figures.']),
          GuideBlock('note', text: 'A stock take can be left open and carried on later, which matters in a shop that cannot close for the afternoon. You can cancel it instead, and nothing changes.'),
          GuideBlock('tip', text: 'Count a few categories at a time, often, rather than the whole shop once a year. You find problems while you can still do something about them.'),
          GuideBlock('warn', text: 'Finalising overwrites the app\'s figures with yours. Count carefully, and look at the differences before you commit.'),
        ],
      ),
      GuideArticle(
        id: 'low-stock',
        title: 'Low stock and reorder levels',
        summary: 'Get told before you run out, not after.',
        keywords: <String>['low stock', 'reorder', 'alert', 'out of stock', 'safety stock', 'running low'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Running out of the thing that sells best is the most expensive mistake a small shop makes, and it is entirely avoidable.'),
          GuideBlock('p', text: 'On each product, set a **Reorder Point** — the level at which you want to be told. For something you sell ten of a day and which takes three days to arrive, thirty is about right, plus a little to be safe.'),
          GuideBlock('p', text: 'Anything at or below its reorder point is marked in **Stock**. Choose **Low stock** at the top to see only those, or **Low-stock report (PDF)** from the menu to take a list to your supplier.'),
          GuideBlock('tip', text: 'Set reorder points on your top twenty lines and leave the rest alone. Twenty useful alerts beat four hundred you learn to ignore.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'customers',
    title: 'Customers',
    icon: 'customers',
    summary: 'Who buys from you, what they owe, and how to keep them coming back.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'add-customer',
        title: 'Add a customer',
        summary: 'A name and a phone number is enough to start.',
        keywords: <String>['customer', 'add', 'new', 'contact', 'phone'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Most customers get added at the till, which is the right moment — you have them in front of you. You can also add one properly, with everything you know about them.'),
          GuideBlock('steps', items: <String>['Put the customer on a sale at the till and save them there, or open **Customers** in the sidebar and choose **Add customer**.', '**Customers** also shows who owes you. Choose **Owes** to see only them, and **Collect** to take a payment.']),
          GuideBlock('note', text: 'SalePilot matches a phone number on its last nine digits, so a number typed with the country code and the same number typed without it are treated as the same person. You will not end up with two records for one customer because of how it was typed.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'money',
    title: 'Money and reports',
    icon: 'money',
    summary: 'What you took, what you spent, what you actually made, and what to tell the tax office.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'dashboard-numbers',
        title: 'What the numbers on your dashboard mean',
        summary: 'Takings, profit and margin are three different things.',
        keywords: <String>['dashboard', 'revenue', 'profit', 'margin', 'takings', 'reports', 'numbers'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'The figures at the top of your dashboard are the health of the shop in five numbers. They are worth understanding properly, because three of them are routinely confused with each other.'),
          GuideBlock('bullets', items: <String>['**Sales** (or revenue) — what you sold, at the price you sold it for, before tax and after discounts. This is not your profit and it is not what is in the drawer.', '**Cost of goods** — what those same goods cost you to buy. This comes from the cost prices on your products.', '**Gross profit** — sales minus cost of goods. This is the money the shop actually generated.', '**Margin** — gross profit as a percentage of sales. Useful because it is comparable between a quiet week and a busy one.', '**Expenses** — rent, wages, transport, airtime. Gross profit minus expenses is what you really made.']),
          GuideBlock('p', text: 'A sale counts on the day you handed over the goods, whether the customer paid cash or took it on account. That is the honest way to measure a shop, but it means your revenue figure and your cash figure will not match — and should not.'),
          GuideBlock('p', text: 'Change the period with the row at the top of **Reports**. **This till only** shows what this computer has sold.'),
          GuideBlock('warn', text: 'If your cost prices are missing or out of date, profit and margin are fiction while sales stays correct. That is the single commonest reason the dashboard looks wrong.'),
        ],
      ),
      GuideArticle(
        id: 'record-expenses',
        title: 'Record what you spend',
        summary: 'Rent, transport, airtime, wages — everything that is not stock.',
        keywords: <String>['expense', 'spend', 'cost', 'rent', 'transport', 'petty cash', 'overhead'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Your takings minus the cost of your goods is not your profit, because the shop costs money to run. Recording expenses is what turns a sales figure into an answer to the question of whether the business is working.'),
          GuideBlock('steps', items: <String>['On the till, open the menu behind your initial and choose **Record expense**.', 'Choose what kind of expense it is, type the amount, and say how it was paid.', 'Add a short note and save.']),
          GuideBlock('p', text: 'A cost that comes out of the till in cash — a delivery fee, a bag of ice — should be recorded here, not left as a difference in the drawer at cash-up.'),
          GuideBlock('tip', text: 'Record expenses the day they happen. A notebook you write up at month end always ends up missing a third of them, and the third you forget is why your profit looks better than your bank balance.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'hospitality',
    title: 'Restaurant, bar and cafe',
    icon: 'hospitality',
    summary: 'A menu instead of a product grid, and bills that stay open on the table.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'open-bills',
        title: 'Open a bill, add to it, settle it',
        summary: 'The way a table or a tab actually works.',
        keywords: <String>['bill', 'tab', 'table', 'open', 'settle', 'print bill', 'rounds'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A bill is a running order with a name on it — Table 4, or a customer\'s name at the bar. Unlike a held sale, it lives on the server, so any waiter on any device can add to it or settle it.'),
          GuideBlock('steps', items: <String>['Take the order on the till as usual.', 'Instead of charging, choose the save-to-bill button and give the bill a name.', 'The till clears and you walk away. The bill stays open.', 'To add a round, choose **Open bills**, pick the bill, add the items and save again.', 'When they ask for the bill, use **Print bill**.', 'When they pay, settle it: it becomes a normal sale with the payment on it.']),
          GuideBlock('warn', text: 'Bills are shared, so they need a connection. With no network you can still ring up and take money, but you cannot open or settle a bill — that is the price of a bill that two waiters can work on at once.'),
          GuideBlock('tip', text: 'Name bills the way your floor is laid out — table numbers, not customer names — and anybody can pick up anybody else\'s section.'),
        ],
      ),
      GuideArticle(
        id: 'table-codes',
        title: 'Let customers order from their table',
        summary: 'Print a code per table. They scan it, join, and order.',
        keywords: <String>['qr', 'code', 'scan', 'table order', 'menu', 'member', 'birthday', 'points'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A customer at a table can scan a code, read your menu on their own phone, and send their order straight to your till. Before they can order they give you their name, their number and their birthday, which makes them a member of your shop.'),
          GuideBlock('steps', items: <String>['Open the menu behind your initial at the top right of the till and choose **Table codes & offers**.', 'Switch **Let customers order from their table** on.', 'Add a code for each table — **+ 10 tables** does ten at once.', 'Print them, cut the cards out and stand one on each table.']),
          GuideBlock('p', text: '**What a member gets.** Points on everything they pay for, exactly as if you had put them on the sale yourself, and a discount on an order they send in around their birthday. You set that discount under **Birthday reward** — how much, and how many days either side of the day itself.'),
          GuideBlock('p', text: '**Offers.** Anything you publish shows on the menu every member sees when they scan in. An offer is an announcement, not a discount: only the birthday reward comes off an order by itself. If you have SMS set up you can text an offer to the members who agreed to hear about them.'),
          GuideBlock('note', text: 'Members are ordinary customers in your customer list — the same records the till, their history and your messages use. Nothing about them lives in a separate place.'),
          GuideBlock('tip', text: 'Renaming or reprinting a code does not change it, so a card already taped to a table keeps working. **Retire** a code to stop it working without losing the orders it took.'),
          GuideBlock('warn', text: 'Switch it off and a scanned code shows nothing at all. That is the way to close table ordering for the night without peeling cards off the tables.'),
        ],
      ),
      GuideArticle(
        id: 'table-order-queue',
        title: 'Take an order a customer sent in',
        summary: 'The queue at the till: accept, decline, and sell it.',
        keywords: <String>['table order', 'queue', 'accept', 'decline', 'qr', 'order'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Orders customers send in from their tables arrive in one list, oldest first, with the table, who sent it, what they asked for and any reward they have been promised.'),
          GuideBlock('steps', items: <String>['The code button in the top bar shows how many orders are waiting. Open it.', 'Read the order and choose **Accept onto the bill**. Its lines go on that table\'s bill, joining one already open for that table.', 'When they ask to pay, open **Open bills**, bring the bill to the till and charge it. The member and their reward are already on the sale.']),
          GuideBlock('p', text: '**If you cannot serve it**, choose **Decline** and say why — "kitchen is closed", "we\'ve run out". The customer reads it on their own phone, so nobody sits waiting for food that is not coming.'),
          GuideBlock('note', text: 'Nothing is sold until you settle it. An accepted order is an order you have taken on, and it becomes a sale the moment the money is taken — that is when stock moves and the member earns their points.'),
          GuideBlock('warn', text: 'Table orders are shared between tills, so they need a connection. Without one you can still ring up and take money as normal; you just cannot see or accept the queue.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'staff',
    title: 'Staff and security',
    icon: 'staff',
    summary: 'Who can sign in, what they are allowed to do, and how to see what they did.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'manager-approvals',
        title: 'Manager approvals',
        summary: 'Let staff do the exceptional thing, with somebody accountable for it.',
        keywords: <String>['approval', 'override', 'manager', 'pin', 'discount', 'refund', 'limit'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'There are a few things a shop does not want a cashier doing alone: a large discount, a refund, paying cash out of the till, or opening the drawer with no sale. SalePilot does not block them — it asks a manager.'),
          GuideBlock('p', text: 'Your shop sets the limits: how much discount is allowed without asking, how big a refund, and so on. Below the limit nothing is asked. Above it, an approval box appears, a manager types their approval PIN, and the action goes through.'),
          GuideBlock('bullets', items: <String>['An approval is good for that one action only. It cannot be kept and spent again.', 'It is bound to the amount it was given for. A manager allowing 20% off has not allowed 90%.', 'It is recorded in the activity log with the manager\'s name, the cashier\'s name and what was approved.']),
          GuideBlock('note', text: 'The server decides whether an approval is needed, not the till. That is why the rule holds the same on the counter till, on a phone and in a browser, and why it cannot be switched off from a device.'),
          GuideBlock('p', text: 'A manager\'s approval PIN is not the same thing as a till PIN. If your managers have not got one yet, ask SalePilot support to set it up.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'billing',
    title: 'Plan and billing',
    icon: 'billing',
    summary: 'What each plan includes, how to pay, and what happens if you do not.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'locked-out',
        title: 'If the shop gets locked',
        summary: 'What a lock means and how to get out of it.',
        keywords: <String>['locked', 'expired', 'suspended', 'payment failed', 'grace', 'cannot sell'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'A shop whose payment is overdue gets a warning banner first, then a short grace period where everything keeps working. A till is never cut off in the middle of a trading day over a payment that has not cleared yet.'),
          GuideBlock('p', text: 'If it is still unpaid after the grace period, the shop is locked. Every screen refuses, because the server refuses — there is nothing useful behind a till whose every tap would fail. The only screen left open is the one that lets you pay, because that is the way out.'),
          GuideBlock('p', text: 'Paying unlocks it immediately. Nothing is lost: your products, your sales, your customers and your books are exactly as you left them.'),
          GuideBlock('note', text: 'A shop can also be locked because an operator suspended it, which looks the same from inside. The message on the lock screen says which it is.'),
          GuideBlock('warn', text: 'Before a lock, make sure anything held on a device has been sent. Check the sync indicator while you can still see it.'),
        ],
      ),
    ],
  ),
  GuideSection(
    id: 'help',
    title: 'When something goes wrong',
    icon: 'help',
    summary: 'The problems that actually come up, and what to do about each one.',
    articles: <GuideArticle>[
      GuideArticle(
        id: 'trouble-sync',
        title: 'Something I did has not appeared on another device',
        summary: 'Almost always the queue, waiting for a connection.',
        keywords: <String>['sync', 'missing', 'not showing', 'offline', 'queue', 'stuck', 'not saved', 'unsent', 'try again'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Work done on a device with no connection sits on that device until it can be sent. Until then, no other device knows about it.'),
          GuideBlock('steps', items: <String>['Open **Sync diagnostics** from the menu behind your initial on the till (or press **F1**). It lists what has been sent and what is still waiting.', 'Get the till onto a working connection and leave the app open for a minute.', 'Use the refresh button at the top of the till to pull down the latest from the server.']),
          GuideBlock('p', text: 'If something has been sitting in the queue for a long time, it may have been refused — an item that no longer exists, say. The diagnostics screen says why.'),
          GuideBlock('warn', text: 'Do not uninstall the app or clear its data to fix a sync problem. The queue is on the device, and clearing it throws the work away.'),
        ],
      ),
      GuideArticle(
        id: 'trouble-scanner',
        title: 'The barcode scanner is not working',
        summary: 'Four things to check, in order.',
        keywords: <String>['scanner', 'barcode', 'not scanning', 'camera', 'bluetooth'],
        blocks: <GuideBlock>[
          GuideBlock('steps', items: <String>['Click or tap somewhere that is not a text box. A plug-in or Bluetooth scanner works by typing, so inside a search field its keystrokes are just text.', 'Scan into something else — a notes app, or the search box — to see whether the scanner is sending anything at all. If nothing arrives, it is the scanner or its pairing, not SalePilot.', 'Check the product actually has that barcode saved against it. A code SalePilot has never seen will say so.', 'For the camera scanner, make sure the app is allowed to use the camera and there is enough light.']),
          GuideBlock('tip', text: 'A scanner that types the code but does not add the item is usually missing its Enter key. Most scanners have a setting, or a configuration barcode in their manual, to add a carriage return after each scan.'),
        ],
      ),
      GuideArticle(
        id: 'trouble-printer',
        title: 'The receipt printer is not printing',
        summary: 'Paper, pairing, port and width.',
        keywords: <String>['printer', 'not printing', 'blank', 'cut off', 'bluetooth', 'paper'],
        blocks: <GuideBlock>[
          GuideBlock('steps', items: <String>['Check the obvious: power, paper the right way round, and the lid properly shut.', 'Open the printer settings and send a test print. If the test fails, the sale is not the problem.', 'For Bluetooth, check the printer is still paired in the device\'s own Bluetooth settings, and that nothing else is connected to it. Most of these printers accept one connection at a time.', 'For a cabled printer, check you have selected the right port.', 'If it prints but comes out cut off or half width, your paper width setting does not match your roll. Set it to 58mm or 80mm to match.']),
          GuideBlock('note', text: 'Printer settings belong to the device, so a printer that works on one till says nothing about another. Each device is set up separately.'),
          GuideBlock('p', text: 'If the printer cannot be made to work right now, you can still give the customer their receipt: send it on WhatsApp, or save it as a PDF.'),
        ],
      ),
      GuideArticle(
        id: 'trouble-numbers',
        title: 'My profit or margin looks wrong',
        summary: 'Four causes, in the order they are usually to blame.',
        keywords: <String>['profit', 'margin', 'wrong', 'numbers', 'cost price', 'reports'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'When the dashboard does not match what you feel the shop is doing, it is nearly always one of these:'),
          GuideBlock('bullets', items: <String>['**Cost prices missing or stale.** Profit is worked out from them. A product with no cost price looks like pure profit; one with last year\'s cost looks better than it is.', '**Expenses not recorded.** Gross profit is before rent, wages and transport. If those are not in, the shop looks far healthier than it is.', '**Credit sales confused with cash.** Revenue counts a sale the day the goods left, paid or not. Money owed to you is revenue, but it is not in the drawer.', '**The wrong period.** Check the dates at the top of the report before anything else.']),
          GuideBlock('p', text: 'Work through them in that order. In practice the first two explain almost every case.'),
        ],
      ),
      GuideArticle(
        id: 'trouble-stock',
        title: 'My stock figure is wrong',
        summary: 'Why it drifts, and how to put it right properly.',
        keywords: <String>['stock', 'wrong', 'count', 'missing', 'negative', 'adjust'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'Stock drifts for ordinary reasons: a delivery not recorded, breakages nobody wrote down, something sold by hand while the till was off, or a return that went back on the shelf without being refunded in the app.'),
          GuideBlock('p', text: 'Put it right with a stock adjustment, or with a stock take if several lines are out. Record a reason — damage, loss, correction — so the history explains itself later.'),
          GuideBlock('warn', text: 'Do not fix stock by ringing up a sale you did not make, or by refunding one you did not give. Both of those put money into your reports that never existed.'),
          GuideBlock('p', text: 'If one line keeps going wrong, open its stock history. It lists every movement with a date and a name, which is usually enough to see what is happening.'),
        ],
      ),
      GuideArticle(
        id: 'trouble-signin',
        title: 'I cannot sign in',
        summary: 'The four reasons, and what each looks like.',
        keywords: <String>['sign in', 'login', 'password', 'locked out', 'cannot', 'forgot'],
        blocks: <GuideBlock>[
          GuideBlock('bullets', items: <String>['**Wrong password.** Use **Forgot password** and set a new one from the link emailed to you.', '**Email not confirmed.** You will be asked for the code that was emailed when you signed up. Use **Resend code** if you no longer have it.', '**Your login was turned off.** Only the shop\'s owner can turn it back on.', '**The shop is locked.** You will see the lock screen rather than a refusal. The shop\'s owner needs to pay the subscription.']),
          GuideBlock('p', text: 'If the password reset email does not arrive, check your junk folder, and check you are using the address you actually signed up with.'),
        ],
      ),
      GuideArticle(
        id: 'elsewhere-desktop',
        title: 'Things you do in the web app instead',
        summary: 'This app is the till and the stockroom. The rest lives in a browser.',
        keywords: <String>['web app', 'browser', 'elsewhere', 'missing', 'books', 'suppliers'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'This app is deliberately narrow: it is built to be fast and reliable at a counter, so it holds selling, refunds, receipts, stock, customers and your reports. Everything else is in the SalePilot web app, signed in with the same email and password.'),
          GuideBlock('bullets', items: <String>['**The books** — ledger, statements, cash flow, VAT.', '**Suppliers and purchase orders** — placing and receiving orders, supplier bills.', '**Quotes and invoices** — paperwork for business customers.', '**Keeping in touch with customers** — loyalty, statements and the WhatsApp inbox.', '**Staff** — adding logins and setting roles.', '**Settings** — shop details, currency, tax, receipts and payment methods.', '**Plan and billing** — choosing and paying for your plan.', '**Rooms** — rooms and bookings for a lodge.']),
          GuideBlock('note', text: 'It is the same shop, not a copy. Anything changed in the browser shows up here on the next refresh.'),
        ],
      ),
      GuideArticle(
        id: 'get-help',
        title: 'Get help from a person',
        summary: 'How to reach us, and what to tell us.',
        keywords: <String>['support', 'help', 'contact', 'whatsapp', 'feedback', 'problem'],
        blocks: <GuideBlock>[
          GuideBlock('p', text: 'If this guide has not answered it, ask us.'),
          GuideBlock('p', text: 'Message the support number your shop was given when it signed up, or use the Support screen in the web app.'),
          GuideBlock('p', text: 'To get a useful answer quickly, tell us four things:'),
          GuideBlock('steps', items: <String>['What you were trying to do.', 'What happened instead — the exact words of any message, if there was one.', 'Which app you were using, and on what: a browser, the Windows till, or Android.', 'The name of the shop.']),
          GuideBlock('tip', text: 'A photo or screenshot of the screen is worth a paragraph of description.'),
        ],
      ),
    ],
  ),
];
