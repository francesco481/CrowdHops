import 'models.dart';

class L10n {
  final AppLanguage lang;

  const L10n(this.lang);

  bool get isEn => lang == AppLanguage.en;

  String t(String ro, String en) => isEn ? en : ro;

  // Navigation
  String get navFriends => t('Prieteni', 'Friends');
  String get navRadar => 'Radar';
  String get navChat => 'Chat';
  String get navSos => 'SOS';

  // Top bar
  String statusSubtitle({required bool sosActive, required bool offline, required int peers}) {
    if (sosActive) return t('SOS trimis', 'SOS sent');
    if (offline) return t('Offline Mesh · $peers aproape', 'Offline Mesh · $peers nearby');
    return 'Online';
  }

  String get lastBreathBanner => t(
        'Baterie scăzută (≤15%) — ultimul tău loc rămâne vizibil grupului.',
        'Low battery (≤15%) — your last location stays visible to your group.',
      );

  // Map
  String get invite => t('Invită', 'Invite');
  String get distance => t('distanță', 'distance');
  String get findFriend => t('Găsește-l', 'Find');
  String get message => t('Mesaj', 'Message');
  String get lost => t('Pierdut', 'Lost');

  // Radar
  String get searchFriendHint => t('Caută persoană...', 'Search person...');
  String get noFriendFound => t('Nicio persoană găsită.', 'No person found.');
  String get lookingFor => t('Îl cauți pe', 'Looking for');
  String toward(String dir, String age) =>
      t('spre $dir · $age', 'toward $dir · $age');
  String yourHeading(int deg) => t('Direcția ta: $deg°', 'Your heading: $deg°');
  String get rotatePhone => t('Rotește telefonul', 'Rotate phone');
  String get waitingForGps =>
      t('Se așteaptă poziția GPS', 'Waiting for your GPS location');
  String get waitingForFriendLocation =>
      t('Se așteaptă locația prietenului', 'Waiting for your friend’s location');
  String get sameLocation =>
      t('Sunteți în același loc', 'You’re at the same location');
  String get holdPhoneFlat =>
      t('Ține telefonul orizontal', 'Hold your phone flat');
  String get compassUnavailable =>
      t('Busola nu este disponibilă', 'Compass unavailable');
  String get simulatedLocations => t('Locații simulate', 'Simulated locations');
  String get selectRadarFriend => t('Alege un prieten', 'Select a friend');
  String get findMeFlash => 'Find Me Flash';
  String get flashHint => t(
        'Ridică telefonul — clipește sincron cu grupul',
        'Raise your phone — flashing in sync with your group',
      );
  String get stop => t('Oprește', 'Stop');

  // Chat & Vibe
  String get tabMessages => t('Mesaje & Canale', 'Messages & Channels');
  String get tabBarsVibe => t('Baruri & Vibe', 'Bars & Vibe');
  String get searchChatsHint => t('Caută prieteni, grupuri...', 'Search friends, groups...');
  String get newGroupBtn => t('Grup', 'Group');
  String get newGroupHint => t('Nume grup (ex. Camping Nord)', 'Group name (e.g. North Camp)');
  String get createBtn => t('Creează', 'Create');
  String get filterAll => t('Toate', 'All');
  String get filterDm => 'DM';
  String get filterGroups => t('Grupuri', 'Groups');
  String get filterOfficial => t('Oficial BP', 'Official BP');
  String get emptyThread => t(
        'Niciun mesaj încă. Trimite un salut în mesh!',
        'No messages yet. Say hi on the mesh!',
      );
  String get officialReadOnlyNote => t(
        'Doar alerte SOS / urgențe și notificări pentru obiecte pierdute și găsite de la Beach, Please!.',
        'Only SOS / emergency alerts and lost & found item notifications from Beach, Please!.',
      );
  String writeIn(String title) => t('Scrie în $title...', 'Message $title...');
  String queueWait(int min) => t('Coadă ~$min min', 'Queue ~$min min');
  String peopleAround(int count) => t('$count persoane în zonă', '$count people nearby');
  String hypeBtn(int count) => t('🔥 Tare ($count)', '🔥 Hype ($count)');
  String crowdedBtn(int count) => t('Aglomerat ($count)', 'Crowded ($count)');

  List<String> get quickStatuses => isEn
      ? const ['On my way (5m)', 'At Bar #4', 'Front Main Stage', 'Low battery!']
      : const ['Ajung în 5 min', 'La Bar #4', 'Față Main Stage', 'Baterie mică!'];

  // SOS
  String get hold3Sec => t('Ține apăsat 3 sec', 'Hold for 3 sec');
  String get dontLift => t('Nu ridica degetul', 'Keep holding');
  String get sosDescription => t(
        'Trimite poziția ta exactă și fișa medicală către echipa de prim ajutor și prietenii tăi, chiar și fără semnal.',
        'Sends your exact location and medical card to first aid and your friends, even without signal.',
      );
  String get helpAlerted => t('Ajutorul a fost alertat', 'Help has been alerted');
  String nearestPoint(String zone, int dist) =>
      t('Cel mai apropiat punct: $zone ($dist m)', 'Nearest medical post: $zone ($dist m)');
  String get cancelSos => t('Anulează Alerta (Sunt bine)', 'Cancel Alert (I am safe)');
  String get emergency112 => t(
        'Nu înlocuiește apelul de urgență 112 când ai semnal.',
        'Does not replace calling 112 when cellular signal is available.',
      );
  String get medicalCardTitle => t('Fișă Medicală', 'Medical ID');
  String get saved => t('Salvat', 'Saved');
  String get bloodType => t('Grupă sangvină', 'Blood type');
  String get allergies => t('Alergii', 'Allergies');
  String get medicalConditions => t('Condiții medicale', 'Medical conditions');
  String get emergencyContact => t('Contact urgență', 'Emergency contact');
  String get saveOnPhone => t('Salvează pe telefon', 'Save on device');

  // QR Modal
  String get addFriendsTitle => t('Adaugă prieteni', 'Add friends');
  String get addFriendsSub => t(
        'Scanați codul față în față, fără internet',
        'Scan this code face-to-face, offline',
      );
  String get myCodeTab => t('Codul meu', 'My code');
  String get scanTab => t('Scanează', 'Scan');
  String get myCodeHint => t(
        'Prietenul îl scanează, apoi îl scanezi și tu pe al lui.',
        'Your friend scans it, then you scan theirs.',
      );
  String get pasteCodeHint => t('sau lipește codul aici', 'or paste the code here');
  String get addFriendBtn => t('Adaugă', 'Add');
  String get addedByQr => t('Adăugat prin QR', 'Added by QR');
  String friendAdded(String name) => t('$name a fost adăugat', '$name was added');
  String alreadyFriend(String name) =>
      t('$name era deja în listă', '$name was already added');
  String get safetyCodeLabel => t('Cod de siguranță', 'Safety code');
  String get compareSafetyCode => t(
        'Comparați codul pe ambele telefoane. Dacă e identic, nimeni nu a schimbat cheile.',
        'Compare this code on both phones. If it matches, nobody swapped the keys.',
      );
  String get scanBack => t(
        'Cererea a fost trimisă automat — prietenul trebuie doar să apese „Acceptă” pe ecranul lui.',
        'Request sent automatically — your friend only needs to tap "Accept" on their screen.',
      );
  String get friendRequestTitle => t('Cerere de prietenie', 'Friend request');
  String friendRequestBody(String name) => t(
        '$name a scanat codul tău QR și vrea să se împrietenească cu tine.',
        '$name scanned your QR code and wants to become friends with you.',
      );
  String get acceptFriendBtn => t('Acceptă prietenia', 'Accept');
  String get declineFriendBtn => t('Refuză', 'Decline');
  String get invalidCode => t('Cod CrowdHops invalid', 'Not a valid CrowdHops code');
  String get ownCode => t('Acesta e codul tău', 'This is your own code');
  String get scanAgain => t('Scanează alt cod', 'Scan another code');
  String get openChat => t('Deschide chat', 'Open chat');
  String get inviteToGroup => t('Invită în grup', 'Invite to group');
  String get groupInviteHint => t(
        'Prietenul scanează codul din tab-ul Scanează și intră în grup.',
        'Your friend scans this from the Scan tab to join the group.',
      );
  String get groupInviteWarning => t(
        'Codul conține cheia grupului: oricine îl scanează sau îl fotografiază poate citi mesajele. Arată-l doar celor care intră în grup.',
        'This code holds the group key: anyone who scans or photographs it can read the messages. Show it only to the people joining.',
      );
  String joinedGroup(String name) => t('Ai intrat în $name', 'You joined $name');
  String alreadyInGroup(String name) =>
      t('Ești deja în $name', 'You are already in $name');
  String get scanAnyHint => t(
        'Scanează codul unui prieten sau al unui grup',
        'Scan a friend\'s or a group\'s code',
      );
  String get cameraUnavailable => t(
        'Camera nu e disponibilă. Lipește codul mai jos.',
        'Camera unavailable. Paste the code below.',
      );

  // Profile
  String get yourProfile => t('Profilul tău', 'Your profile');
  String get languageTitle => t('Limbă / Language', 'Language / Limbă');
  String get identityTitle => t(
        'Identitate Festival (Lost & Found + SOS)',
        'Festival Identity (Lost & Found + SOS)',
      );
  String get identitySub => t(
        'Numele și prenumele sunt folosite doar ca Beach, Please! SOS & Lost & Found să îți poată da mesaj dacă ai pierdut un act, telefon sau bun personal.',
        'Your first and last name are used so Beach, Please! SOS & Lost & Found can message you if a lost ID, phone, or item is found.',
      );
  String get firstName => t('Prenume', 'First name');
  String get lastName => t('Nume', 'Last name');
  String get saveName => t('Salvează numele', 'Save name');

  // First-run Onboarding
  String get onboardingTitle => t('Bun venit la CrowdHops', 'Welcome to CrowdHops');
  String get onboardingSub => t(
        'Introdu numele și prenumele tău pentru a te conecta cu prietenii prin Bluetooth (fără internet), pentru SOS și pentru Lost & Found.',
        'Enter your first and last name to connect with friends over Bluetooth (offline), SOS, and Lost & Found.',
      );
  String get onboardingNameRequired => t(
        'Te rugăm să completezi atât prenumele, cât și numele.',
        'Please enter both your first name and last name.',
      );
  String get continueBtn => t('Continuă', 'Continue');
  String get onboardingHeadline => t(
        'Îți găsești gașca chiar și fără semnal',
        'Find your crew even without signal',
      );
  String get onboardingNote => t(
        'Fără conturi și fără numere de telefon.',
        'No accounts and no phone numbers.',
      );

  // Disconnect friends & leave groups before rename
  String connectedFriendsTitle(int count) => t(
        'Prieteni conectați ($count)',
        'Connected friends ($count)',
      );
  String joinedGroupsTitle(int count) => t(
        'Grupuri active ($count)',
        'Active groups ($count)',
      );
  String renameDisconnectNotice(int friends, int groups) => t(
        'Dacă îți schimbi numele, vei fi șters de peste tot (prieteni, grupuri și istoricul local).',
        'Changing your name will remove you from everywhere (all friends, groups, and local history).',
      );
  String get disconnectFriendBtn => t('Deconectează', 'Disconnect');
  String get leaveGroupBtn => t('Ieși din grup', 'Leave group');
  String disconnectAllBtn(int friends, int groups) => t(
        'Deconectează prietenii ($friends) și ieși din grupuri ($groups)',
        'Disconnect friends ($friends) & leave groups ($groups)',
      );
  String get disconnectAllConfirmTitle => t(
        'Te deconectezi și ieși din grupuri?',
        'Disconnect friends & leave groups?',
      );
  String disconnectAllConfirmBody(String summary) => t(
        'Vei întrerupe prietenia și vei ieși din: $summary. Istoricul lor va fi șters local.',
        'You will disconnect and leave: $summary. Local history for them will be wiped.',
      );
  String get renameConfirmTitle => t(
        'Schimbi numele și prenumele?',
        'Change your first and last name?',
      );
  String renameConfirmBody(int friends, int groups) => t(
        'Înainte de a salva noul nume, te vei deconecta de la toți prietenii ($friends), vei ieși din toate grupurile ($groups) și cheile tale vor fi resetate.',
        'Before saving your new name, you will disconnect from all friends ($friends), leave all groups ($groups), and reset your keys.',
      );
  String get renameConfirmBtn => t(
        'Deconectează și salvează',
        'Disconnect & Save',
      );
  String get wipingTitle => t('Se șterg datele...', 'Wiping data...');
  String get wipingStepFriends =>
      t('Se deconectează prietenii...', 'Disconnecting friends...');
  String get wipingStepGroups => t(
        'Se iese din grupuri și se șterge istoricul...',
        'Leaving groups & wiping history...',
      );
  String get wipingStepKeys => t(
        'Se resetează cheile și se salvează noul nume...',
        'Rotating keys & saving new name...',
      );
  String get wipingDoneTitle => t('Totul s-a terminat!', 'All done!');
  String wipingDoneSub(String fullName) => t(
        'Toți prietenii, grupurile și mesajele vechi au fost șterse. Identitatea nouă este activă: $fullName.',
        'All previous friends, groups, and messages were wiped. Your new identity is active: $fullName.',
      );
  String get doneBtn => t('Gata', 'Done');
  String get pushInAppTitle => t('Notificări Push & In-App', 'Push & In-App Notifications');
  String get pushInAppSub => t(
        'Alerte instant pentru mesaje, SOS și Lost & Found',
        'Instant alerts for messages, SOS, and Lost & Found',
      );
  String get ghostModeTitle => t('Mod Invizibil (Ghost Mode)', 'Ghost Mode');
  String get ghostModeSub => t(
        'Prietenii nu îți mai văd poziția pe hartă',
        'Friends can no longer see your location on the map',
      );
  String get batterySaverTitle => t(
        'Economisire automată sub 15%',
        'Auto power saver under 15%',
      );
  String get batterySaverSub => t(
        'Păstrează ultimul tău loc vizibil grupului când bateria e critică',
        'Keeps your last spot visible to your group when battery is critical',
      );
  String get lostItemTestTitle => t(
        'Notificare Lost & Found pe numele meu',
        'Lost & Found alert in my name',
      );
  String lostItemTestSub(String fullName, bool sent) => sent
      ? t('Mesaj primit în „Beach, Please! Official & SOS”',
          'Message received in "Beach, Please! Official & SOS"')
      : t('Exemplu mesaj când un bun pe numele $fullName este găsit',
          'Sample alert when an item belonging to $fullName is found');
  String get testBtn => t('Testează', 'Test');

  // Notifications Sheet
  String get notificationsTitle => t('Notificări', 'Notifications');
  String get notificationsSub => t(
        'Push pe telefon + alerte în aplicație',
        'Device Push + in-app alerts',
      );
  String get markAllRead => t('Citite toate', 'Mark all read');
  String get pushCardTitle => t(
        'Notificări Push (background / lock screen)',
        'Push Notifications (background / lock screen)',
      );
  String pushStatus(String perm) {
    if (perm == 'granted') {
      return t('Permisiune acordată — primești Push instant',
          'Permission granted — instant Push active');
    }
    if (perm == 'denied') {
      return t('Blocate din setările browserului / telefonului',
          'Blocked in browser / phone settings');
    }
    return t('Apasă Activează pentru notificări Push pe sistem',
        'Tap Enable to allow system Push notifications');
  }

  String get enableBtn => t('Activează', 'Enable');
  String get testNewMsgBtn => t('Test mesaj nou', 'Test new message');
  String get testLostFoundBtn => t('Test Lost & Found', 'Test Lost & Found');
  String get noNotifications => t('Nu ai notificări încă.', 'No notifications yet.');

  // Smart Meeting
  String get smartMeetingTitle => t('Smart Meeting', 'Smart Meeting');
  String get smartMeetingSub => t(
        'Calculat după distanțele voastre și aglomerație',
        'Scored by your distances and crowd density',
      );
  String get bestSpotBadge => t('CEL MAI BUN LOC', 'BEST SPOT');
  String get lowCrowdTag => t('Zonă aerisită', 'Low crowd');
  String get mediumCrowdTag => t('Moderat', 'Moderate crowd');
  String get busyCrowdTag => t('Aglomerat', 'Crowded');
  String nearFriendTag(String name) => t('Aproape de $name', 'Near $name');
  String avgMaxStats(int avg, int max) =>
      t('Medie $avg m · Max $max m', 'Avg $avg m · Max $max m');
  String get proposeMeetingBtn => t('Propune aici', 'Suggest spot');
  String get activeMeetingLabel => t('Întâlnire', 'Meetup');
  String get navigateMeeting => t('Mergi spre loc', 'Navigate');
  String get clearMeeting => t('Anulează', 'Clear');
  String meetingProposedMsg(String zone, int avg) => t(
        '📍 Smart Meeting propus: $zone (medie $avg m)',
        '📍 Smart Meeting: $zone (avg $avg m)',
      );

  String localizeSubtitle(String subtitle) {
    if (!isEn) return subtitle;
    return switch (subtitle) {
      'Urgențe SOS & obiecte găsite · doar citire' =>
        'SOS emergencies & lost items · read-only',
      'Grup privat · Tu, Alex, Mara, Vlad' =>
        'Private group · You, Alex, Mara, Vlad',
      'Privat · E2EE' || 'DM · E2EE' => 'DM · E2EE',
      'Baterie scăzută (12%)' => 'Low battery (12%)',
      'Grup privat · E2EE' => 'Private group · E2EE',
      _ => subtitle,
    };
  }
}
