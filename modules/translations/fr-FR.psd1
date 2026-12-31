@{
    # ==========================================
    # adb_*.ps1 (adb_transport, adb_telemetry, adb_apps, adb_device_settings)
    # ==========================================
    FeatureNotImplemented = "Cette fonctionnalite n'est pas encore implementee"
    NoHeadsetToAdd = "Aucun casque detecte a ajouter !"
    ADBServerNotRunning = "Le serveur ADB n'est pas en cours d'execution. Demarrage..."
    ADBServerStarted = "Serveur ADB demarre avec succes"
    ADBServerAlreadyRunning = "Le serveur ADB est deja en cours d'execution (PID : {0})"
    FailedStartADBServer = "Impossible de demarrer le serveur ADB : {0}"
    ADBServerStopped = "Serveur ADB arrete"
    ADBServerStopFailed = "Impossible d'arreter le serveur ADB : {0}"
    ADBNotFound = "ADB introuvable a {0}"
    ApkNotFound = "APK introuvable : {0}"
    NoHeadsetDetected = "Aucun casque detecte"
    HeadsetDetected = "Casque detecte : {0} [ {1} ]"
    ApkAlreadyInstalled = "L'APK {0} est deja installe (version {1})"
    Reinstalling = "Reinstallation"
    InstallingApk = "Installation de l'APK..."
    ApkInstallFailed = "Echec de l'installation de l'APK"
    ConfiguringPermissions = "Configuration des permissions..."
    ActivatingWifiAdbMode = "Activation du mode WiFi ADB..."
    ErrorOccurred = "ERREUR : {0}"
    UsbDebugNotAuthorized = "Debug USB non autorise : acceptez le debug USB sur le casque"
    UserCancelled = "Annulation demandee par l'utilisateur"
    NoUsbHeadsetOrDaemonIssue = "Aucun casque USB detecte ou probleme avec le demon ADB"
    DeveloperModeHint = "--> Le casque est-il en mode developpeur ?"
    MaxAttemptsReached = "Nombre maximum de tentatives atteint ({0})"
    ADBExecutableNotFound = "Executable ADB introuvable a {0}"
    SearchingUsbHeadset = "Recherche d'un casque connecte en USB..."
    NoUsbAdbDevice = "Aucun peripherique ADB USB detecte"
    BackToMainMenu = ">> Retour au menu principal..."
    CurrentlyConnectedSsid = "Connecte actuellement au SSID : {0}"
    HeadsetNotConnectedToSsid = "Le casque n'est pas connecte au SSID {0}."
    SwitchToSsidPrompt = "Connecter le casque au SSID {0} (defini dans la config) ? [Y/N]"
    KeepingCurrentWifi = "Conservation du WiFi actuel. Activation du ADB sur WiFi uniquement."
    UsbAdbDeviceDetected = "Peripherique ADB USB detecte."
    ADBExecutionFailed = "Echec de l'execution d'ADB : {0}"
    ActivatingWifiNetwork = "Activation du reseau WIFI {0} sur le casque {1} [{2}]"
    RetrievingIp = "Recuperation de l'adresse IP..."
    UnableRetrieveIp = "Impossible de recuperer l'IP. Verifiez la connexion WiFi du casque."
    ActivatingWifiAdbPort = "Activation du WiFi ADB sur le port {0}..."
    CheckingPortOpen = "Verification du port {0}..."
    PortOpened = "Port {0} ouvert avec succes sur {1}"
    IpAlreadyKnown = "L'IP du casque est deja presente dans la liste des casques connus"
    PortOpenFailed = "Echec de l'ouverture du port {0}"
    ADBError = "ERREUR : {0}"
    UsbInstallPrompt = "OPTIONNEL : Voulez-vous installer OculusWirelessAdb ? (Y/n)"
    AddToKnownPrompt = "Voulez-vous l'ajouter aux casques connus ? (Y/N)"
    HeadsetNamePrompt = "Quel nom voulez-vous lui donner ?"
    AddingHeadsetToList = "Ajout du casque a la liste"
    ReturnToMainMenu = ">> Retour au menu principal"
    NoUsbHeadsetDetectedPrompt = "Aucun casque USB detecte. Connectez-le via USB et appuyez sur ENTER (Q pour quitter)."
    RetryPrompt = "Recommencer ? [Entree pour reessayer ({0}/{1}) ; 0 pour quitter]"
    UserCancelledUsbDetection = "Utilisateur a annule la detection USB."
    NoUsbAdbDeviceFound = "Aucun peripherique ADB USB trouve apres {0} tentatives."
    UsbHeadsetConnected = "Casque USB connecte : '{0}' ({1})"
    UsbWifiAdbEnabled = "ADB WiFi active pour '{0}' sur {1}:{2}"
    UsbHeadsetNoWifiIp = "Le casque USB '{0}' n'a pas d'IP WiFi - ADB sans fil ignore."
    UsbHeadsetIpUpdated = "IP mise a jour pour '{0}' : {1} -> {2}"
    QueryControllerStatus = "Interrogation du statut du controleur via OVRRemoteService pour {0}"
    ControllerStatusFailed = "Impossible de recuperer le statut du controleur via OVRRemoteService : {0}"
    DumpsysUnknownCommand = "'dumpsys' a retourne 'unknown command' - le mode developpeur n'est peut-etre pas active sur le casque"
    ControllerBatteryStatus = "Casque {0} Controleur {1} : Batterie={2}% Statut={3} Tracking={4}"
    BatteryStatusQuery = "Interrogation du statut de la batterie pour l'appareil {0}"
    NoBatteryData = "Aucune donnee de batterie retournee par adb pour {0}"
    BatteryStatus = "Statut de la batterie pour {0} : Niveau={1}% En charge={2} Temp={3}C Max charge={4}W"
    DisconnectingAll = "Tous les peripheriques ADB sont maintenant deconnectes"
    NoActiveAdbConnection = "Aucune connexion ADB active pour {0}, tentative de connexion..."
    DisconnectFailed = "Echec de la deconnexion des peripheriques ADB : {0}"
    HeadsetRebooting = "Redemarrage du casque {0}..."
    HeadsetShuttingDown = "Extinction du casque {0}..."
    HeadsetRecentering = "Recentrage de la vue du casque {0}..."
    AdbWifiAlreadyConnected = "ADB WiFi deja connecte a {0}"
    AdbWifiConnecting = "Connexion au casque {0} via ADB WiFi..."
    AdbWifiPingFailed = "Le casque {0} n'est pas joignable sur le reseau (ping echoue)"
    AdbWifiPortClosed = "Le port ADB {0} n'est pas ouvert sur {1} - le WiFi ADB n'est pas actif"
    AdbWifiDevModeHint = "--> Verifiez que le mode developpeur est active et que le WiFi ADB est lance sur le casque"
    AdbWifiConnected = "Connecte a {0} via ADB WiFi"
    AdbWifiConnectFailed = "Echec de la connexion ADB WiFi a {0} : {1}"
    AdbCmdDeviceNull = "Invoke-AdbCommand : le parametre Device est null"
    AdbCmdPingFailed = "Le peripherique {0} n'est pas joignable (ping echoue)"
    AdbCmdPortClosed = "Le port ADB {1} est ferme sur {0} - verifiez que le mode developpeur est active"
    AdbCmdWifiNotConnected = "ADB WiFi non connecte a {0} apres tentative de connexion"
    AdbCmdUsbNotDetected = "Aucun peripherique ADB USB detecte"
    AdbCmdUsbUnauthorized = "Debug USB non autorise sur {0} - acceptez l'invite sur le casque"
    AdbCmdFailed = "Commande ADB echouee sur {0} (code {2}) : '{1}' -> {3}"
    AppNotFound         = "L'application '{0}' n'est pas installee sur {1}"
    AppNotThirdParty    = "'{0}' est une application systeme et ne peut pas etre desinstallee sur {1}"
    AppUninstalling     = "Desinstallation de '{0}' sur {1}..."
    AppUninstallSuccess = "Application '{0}' desinstallee avec succes sur {1}"
    AppUninstallFailed  = "Echec de la desinstallation de '{0}' sur {1} : {2}"
    ApkFileNotFound     = "Aucun fichier .apk trouve dans : {0}"
    ApkInstallSuccess   = "Application '{0}' installee avec succes sur {1}"
    ObbFolderFound      = "Dossier OBB trouve pour '{0}', envoi vers le casque..."
    ObbPushSuccess      = "Donnees OBB pour '{0}' envoyees avec succes vers {1}"
    ObbPushFailed       = "Echec de l'envoi des donnees OBB pour '{0}' vers {1} : {2}"
    AppUpdateChecking    = "Verification des mises a jour en attente sur {0}..."
    AppUpdateFound       = "{0} mise(s) a jour en attente trouvee(s) sur {1}"
    AppUpdateNoPending   = "Aucune mise a jour en attente sur {0}"
    AppUpdateStarting    = "Demarrage de la mise a jour de '{0}' sur {1}..."
    AppUpdateSuccess     = "Mise a jour lancee avec succes pour '{0}' sur {1}"
    AppUpdateFailed      = "Echec du lancement de la mise a jour de '{0}' sur {1}"
    AppUpdateNotFound    = "Aucune session de mise a jour trouvee pour '{0}' sur {1}"

    # ==========================================
    # console_manager.ps1
    # ==========================================
    # Main Menu
    EnableWifiADB = " +. Activer Wifi ADB sur un casque connecte en USB "
    VideoRecastTitle = "== RECAST VIDEO - RTSP / WebRTC =="
    VideoRecastHeader = "Copier une URL de flux dans le presse-papiers"
    VideoRecastProtocol = "Protocole : {0}  |  [P] Changer de protocole"
    VideoRecastURLLine = " {0}. {1,-20}  {2}"
    VideoRecastCopied = "  Copie dans le presse-papiers : {0}"
    VideoRecastInvalidChoice = "  Choix invalide. Appuyez sur une touche pour revenir."
    MenuWebServerDisabled = "Le serveur web est desactive dans config.json. Activez-le dans Configuration pour utiliser cette option."
    ServicesRunning = "EN COURS (PID {0})"
    ServicesStopped = "ARRETE"
    ServicesWebServerRestarted = "Serveur web redemarre."
    ServicesWebServerStopped   = "Serveur web arrete."
    ServicesMediaMtxRestarted  = "Redemarrage de MediaMtx demande : le moniteur le redemarre avec les captures en cours."
    ServicesMediaMtxStopped    = "Arret de MediaMtx demande."
    EnterChoice = "Entrez votre choix"
    PressEnterToContinue = "Appuyez sur Entree pour continuer"
    PingKO = "PING {0} KO -> Retour au menu precedent dans 5s."
    InternetOK = "Connexion reseau internet operationnelle"
    InternetProblem = " Probleme de connexion a internet "
    Goodbye = "Au revoir ! Fermeture de l'application et des processus associes..."
    Restarting = "Redemarrage de l'application - fermeture de l'instance actuelle et relancement..."
    HostShutdownConfirm = "ATTENTION : ceci va eteindre l'ordinateur physique qui execute VR HEADSET MANAGER. Il devra etre rallume manuellement."
    HostShutdownConfirmPrompt = "Tapez YES pour eteindre ce PC, REBOOT pour le redemarrer"
    HostShutdownScheduled = "Extinction de l'ordinateur hote programmee dans {0}s"
    # SubMenu Stream
    SelectHeadsetToStream = "=== [1] SELECTIONNER LE CASQUE A STREAMER ==="
    AddHeadsetFirst = " Ajoutez d'abord un casque ! "
    YourChoiceCancel = " Votre choix (0 pour annuler) >>"
    ReturnPrevious = "Retour au menu precedent."
    InvalidID = "ID '{0}' invalide ou option non reconnue. Veuillez entrer un ID valide, ou '0' pour annuler."
    # SubMenu Add
    ReturnPreviousMenu = "`t 0. Revenir au menu precedent"
    YourChoice = " Votre choix >>"
    NetworkScanLaunch = "Lancement du scan reseau pour ajout de casque."
    ManualAdd = "Ajout manuel d'un casque."
    ManualModify = "Modification manuelle d'un casque."
    RemoveHeadset = "== SUPPRESSION D'UN CASQUE =="
    InvalidOption = "Option invalide. Veuillez entrer 1, 2, 3 ou 0."
    # SubMenu Edit
    ModifyHeadsetManually = "=== [3] MODIFIER UN CASQUE MANUELLEMENT ==="
    NoHeadsetToModify = "Aucun casque a modifier."
    EnterIDToModify = "Entrez l'ID du casque a modifier (ou 0 pour revenir au menu)"
    ReturnFromEdit = "Retour au menu precedent depuis l'edition."
    InvalidIDRetry = "ID invalide. Veuillez recommencer."
    ModifiableFields = "Champs modifiables :"
    FieldName = "1. Name"
    FieldIPAddress = "2. IPAddress"
    FieldScrcpyAutoRestart = "3. scrcpy_AutoRestart"
    FieldRecording = "4. Recording"
    FieldScrcpyProfile = "5. ScrcpyProfile ([L/R]-[D/N]-FPS-BW, ex. R-N-45-20)"
    EnterFieldNumber = "Entrez le numero du champ a modifier (1-5)"
    InvalidFieldNumber = "Numero de champ invalide. Veuillez recommencer."
    CurrentValue = "Valeur actuelle de '{0}' : {1}"
    EnterNewValueBool = "Entrez la nouvelle valeur pour '{0}' (True/False)"
    InvalidBoolValue = "Valeur invalide. Veuillez entrer True ou False."
    InvalidScrcpyProfileFormat = "Format de profil invalide. Format attendu : [L/R]-[D/N]-FPS-BW (ex. R-N-45-20)"
    EnterNewValue = "Nouvelle valeur pour le champ '{0}'"
    # SubMenu Remove
    NoHeadsetFound = "Aucun casque trouve dans le fichier. Aucune suppression possible."
    NoHeadsetToDelete = "Il n'y a aucun casque a supprimer."
    RemoveHeadsetTitle = "=== [3] SUPPRESSION D'UN CASQUE ==="
    EnterIDToDelete = "`t [1-{0}] : Saisir l'ID du casque a supprimer "
    DeleteAll = "`t ALL : Supprimer TOUS les casques"
    ReturnPreviousOption = "`t 0   : Revenir au menu precedent"
    ConfirmDeleteAll = "Etes-vous sur de vouloir supprimer tous les casques ? (y/n)"
    AllDeleted = "Tous les casques ont ete supprimes du fichier."
    AllDeletedMsg = "Tous les casques ont ete supprimes"
    DeletionCancelled = "Suppression annulee."
    InvalidIDOrOption = "ID invalide ou option non reconnue. Veuillez entrer un ID valide, 'ALL' ou '0'."
    # SubMenu Manage
    ManageHeadset = "=== [4] GESTION D'UN CASQUE ==="
    InstallOculusApp = "`t 1. Installer l'application Oculus Wifi ADB sur un casque (USB + mode developpeur obligatoire)"
    EnableWifiADBOnly = "`t 2. Activer le Wifi ADB sur un casque uniquement (USB + mode developpeur obligatoire)"
    InstallApp = "`t 3. Installation d'une application (Not available)"
    LaunchApp = "`t 4. Lancement d'une application dans le casque(Not available)"
    KillApp = "`t 5. Kill d'une application dans le casque (Not available)"
    UninstallApp = "`t 6. Desinstallation d'une application dans le casque (Not available)"
    InstallOculusTitle = "== INSTALLATION DE L'APPLICATION OCULUS WIFI ADB (USB CONNECTION REQUISE) =="
    StartWifiADB = "== DEMARRAGE DU WIFI ADB (USB CONNECTION REQUISE) =="
    AppManager = "== GESTIONNAIRE D'APPLICATION =="
    NotDeveloped = "Cette fonctionnalite n'est pas encore developpee"
    UnrecognizedOption = "Option non reconnue. Veuillez entrer un ID valide, ou '0'."
    ReturnMainMenu = "Retour au menu principale"
    # SubMenu ScrcpyTracking
    NoHeadsetInFile = "Aucun casque trouve dans le fichier de casques connus."
    Separator = "------------------------------------------"
    Return = "0. Retour"
    Choice = "Choix"
    # SubMenu Recording
    IDNameScrcpyProfile = "[ID] `t NOM              `t Oeil | Audio | FPS | Debit"
    # SubMenu FilesAndFolders
    OpenRecordings = "Ouverture du dossier des enregistrements."
    OpenLogs = "Ouverture du dossier des logs."
    OpenApp = "Ouverture du dossier de l'application."
    OpenConfig = "Ouverture du fichier de configuration."
    OpenKnownHeadsets = "Ouverture du fichier de configuration des casques connus."
    # Selecteur de log (equivalent console de la liste deroulante de help.html).
    # Groupe imbrique volontairement : Import-PowerShellDataFile limite un
    # hashtable a 500 paires de premier niveau et ce fichier en est proche.
    Logs = @{
        OpenLogFile = "`t 6. Ouvrir un fichier de log specifique"
        SelectType  = "Selectionnez un type de log :"
        SelectFile  = "Selectionnez un fichier de log :"
        NoFiles     = "Aucun fichier de log trouve dans '{0}'."
        Opening     = "Ouverture du fichier de log : {0}"
        Cancel      = "`t 0. Annuler"
        BundleBuilding = "Creation du zip des logs pour le support..."
        BundleDone     = "Zip de support cree : {0} ({1} fichiers, {2} Mo). Envoyez ce fichier pour analyse."
        BundleFailed   = "Echec du zip de support : {0}"
        BundleProgress = "  {0} % - {1} / {2} Mo lus, {3} / {4} fichiers, zip {5} Mo"
    }
    # Open-File
    FileNotExist = "Le fichier '{0}' n'existe pas."

    # ==========================================
    # config_files_loader.ps1
    # ==========================================
    CsvFileNotFound = "Le fichier CSV des casques n'existe pas au chemin : {0}"
    CsvFileEmpty = "Fichier CSV vide ou ne correspond pas aux exigences."
    CsvHeadersMismatch = "Les en-tetes du fichier CSV ne correspondent pas aux exigences. En-tetes manquants ou supplementaires detectes."
    CsvNoDataRows = "Le fichier CSV existe avec les bons en-tetes mais ne contient aucune ligne de donnees."
    CsvValidationPassed = "Validation du fichier CSV reussie : bons en-tetes et donnees presentes."
    CsvValidationError = "Erreur lors de la validation du fichier CSV des casques : {0}"

    # ==========================================
    # scripts_init.ps1
    # ==========================================
    TranslationsLoaded = "Traductions chargees pour la langue : {0}"
    LogRetentionPurged = "Suppression de {0} ancien(s) fichier(s) de log de plus de {1} jours."
    NetworkProfileCurrent = "Profil reseau actuel : {0}"
    NetworkProfileFailed = "Impossible de recuperer le profil reseau : {0}"
    FirewallRuleCreating = "Creation d'une regle de pare-feu pour ADB.exe"
    FirewallRuleExists = "La regle de pare-feu existe deja et est correctement configuree"
    FirewallRuleFailed = "Impossible de gerer la regle de pare-feu : {0}"
    FirewallConfigSkipped = "Configuration du pare-feu pour ADB echouee ou ignoree"
    FirewallSetupIncomplete = "Une ou plusieurs taches de configuration approuvees n'ont pas pu etre confirmees ensuite ({0}). Windows peut encore bloquer ces fonctionnalites - relancez l'application en tant qu'administrateur, ou appliquez la ou les regles manuellement."
    WebServerAlreadyRunning = "Serveur web deja en cours d'execution sur le port {0} (PID {1})"
    WebServerStale = "Le serveur web PID {0} ne repond plus sur le port {1} - redemarrage"
    WebServerLinkLine    = "  http://{0}:{1}/ {2}"
    WebServerStarted = "Serveur web demarre sur le port {0} (PID {1})"
    WebServerStopped = "Serveur web arrete (PID {0})"
    MdnsResponderStarted   = "Repondeur mDNS demarre - vous pouvez naviguer vers http://{0}.local:{1}"
    MdnsResponderStopped   = "Repondeur mDNS arrete"
    MdnsResponderError     = "Le repondeur mDNS n a pas pu se lier au port 5353 : {0}"
    MdnsFirewallRuleExists = "Regle pare-feu mDNS deja a jour (UDP 5353)"
    WebServerConfigReadFailed     = "[WebServeur] Impossible de lire config.json, port par defaut {0} utilise"
    WebServerDisabled             = "[WebServeur] Le serveur web est desactive dans config.json. Arret."
    WebServerWebsiteFolderNotFound = "[WebServeur] ERREUR : dossier website introuvable : {0}"
    WebServerStartingOnPort       = "[WebServeur] Demarrage sur le port {0}..."
    WebServerServingFrom          = "[WebServeur] Fichiers servis depuis : {0}"
    WebServerNoLanAddress         = "[WebServeur] AVERTISSEMENT : Aucune adresse LAN RFC 1918 trouvee. Le serveur ecoute sur toutes les interfaces."
    WebServerListenerFailed       = "[WebServeur] ERREUR : Impossible de demarrer l'ecouteur sur le port {0}"
    WebServerUrlAclHint           = "[WebServeur] Verifiez que l'ACL URL est enregistree (lancer l'appli une fois en admin, ou voir computer_setup.ps1)"
    WebServerListenerError        = "[WebServeur] {0}"
    WebServerListening            = "[WebServeur] En ecoute sur http://+:{0}/ - Ctrl+C pour arreter"
    AwakeModeActivated = "Mode eveil active : le verrouillage ecran et la veille sont desactives."
    AwakeModeDeactivated = "Mode eveil desactive : comportement de veille/verrouillage normal restaure."
    DefenderExclusionSkipped    = "Exclusion Windows Defender : protection temps reel inactive ou dossier deja exclu"
    DefenderExclusionPending    = "Exclusion Windows Defender : planification de la tache pour {0}"
    CriticalBinariesMissingTitle = "CRITIQUE : des fichiers programme requis sont introuvables - l'application ne peut pas demarrer"
    CriticalBinariesMissingHint  = "Verifiez que le dossier 'sources' est complet et que les chemins de config.json sont corrects, puis redemarrez."
    PressEnterToExit             = "Appuyez sur Entree pour quitter"

    # ==========================================
    # headsets_manager.ps1
    # ==========================================
    HeadsetCsvPathEmpty = "Le chemin du fichier CSV des casques est vide ou non defini."
    HeadsetCsvNotFound = "Le fichier CSV specifie n'existe pas : {0}"
    HeadsetCsvReadError = "Erreur lors de la lecture du fichier CSV."
    NoHeadsetToDisplay = "Aucun casque connu a afficher !"
    InvalidFieldsIgnored = "Les champs suivants sont invalides et seront ignores : {0}"
    NoHeadsetFoundInFile = "Aucun casque trouve a afficher dans {0}."
    NoHeadsetInInfosFile = "Aucun casque VR trouve dans le fichier {0}."
    HeadsetIpExists = "Un casque avec l'IP {0} existe deja dans la liste !"
    HeadsetSerialExists = "Un casque avec le numero de serie {0} existe deja dans la liste ('{1}')."

    # ==========================================
    # Base de donnees embarquee (SQLite)
    # NOTE : regroupe sous une seule cle de premier niveau, pour la meme raison
    # que Discovery et Kiosk. Utiliser $msg.Database.* (resolution via
    # Get-MessageString quand la cle arrive sous forme de chaine pointee).
    # ==========================================
    Database = @{
        AssemblyNotFound   = "Moteur de base de donnees introuvable : System.Data.SQLite.dll est absent de '{0}'."
        InteropNotFound    = "Moteur de base de donnees introuvable : SQLite.Interop.dll est absent de '{0}'. Ce fichier doit se trouver dans le sous-dossier x64, a cote de System.Data.SQLite.dll."
        InitFailed         = "La base de donnees n'a pas pu etre ouverte ou creee : {0}"
        IntegrityFailed    = "Echec du controle d'integrite de la base de donnees : {0}"
        RestoredFromBackup = "Base de donnees restauree depuis la sauvegarde '{0}'."
        NoBackupAvailable  = "La base de donnees est endommagee et aucune sauvegarde utilisable n'a ete trouvee. Demarrage sur une base vide."
        SchemaMigrated     = "Schema de la base de donnees mis a jour en version {0}."
        SchemaMismatch     = "Version de schema incoherente : le fichier est en version {0} alors que cette version attend {1}. Redemarrez l'application."
        Ready              = "Base de donnees prete (role {0}, schema version {1})."
    }

    # ==========================================
    # Messages du registre des casques
    # NOTE: regroupes sous une seule cle de premier niveau, meme raison que
    # Database ci-dessus - la table de premier niveau est a sa limite de 500
    # paires. Utiliser $msg.Headset.*
    # ==========================================
    Headset = @{
        NameExists    = "Un casque nomme '{0}' existe deja (ID {1}). Le nom identifie un casque dans les fonctions applications, favoris et minuteur : il doit etre unique."
        ExportedTo    = "Registre des casques exporte vers {0}"
        NameAmbiguous = "Plusieurs casques portent le nom '{0}'. Utilisation de l'ID {1}. Renommez-en un : les applications et les favoris sont resolus par nom et seront rattaches au mauvais casque."
        ScrcpyOptSetDefaultView = "Definir la vue par defaut pour ce modele (utilisee pour les nouveaux casques)"
        # --- WiFi push (console + POST /api/headsets/push-wifi) ---
        WifiMenuEntry     = "7. Envoyer un reseau WiFi vers un casque"
        WifiPickHeadset   = "ID du casque (0 pour revenir)"
        WifiPickNetwork   = "Numero du reseau WiFi (0 pour revenir)"
        WifiNoNetworks    = "Aucun reseau WiFi enregistre sur ce serveur (Configuration -> Reseaux WiFi)."
        WifiScanning      = "Recherche des reseaux visibles par le casque..."
        WifiNotVisible    = "Le casque ne voit pas '{0}' - rien n'a ete envoye, il reste sur son reseau actuel."
        WifiVisibleKnown  = "Reseaux visibles par ce casque et connus du serveur : {0}"
        WifiPushOk        = "Le casque '{0}' a ete bascule sur le reseau WiFi '{1}'."
        WifiPushFailed    = "Echec de l'envoi WiFi : {0}"
        WifiPreferredTag  = "(prefere)"
        # --- Ligne d'etat VRMonitor de l'en-tete du menu principal (Get-VRMonitorStatusText) ---
        MonitorRunning    = "Surveillance des casques : active"
        MonitorRestarted  = "Surveillance des casques : active - redemarree automatiquement {0} fois, derniere a {1}"
        MonitorDown       = "Surveillance des casques : ARRETEE - redemarrage automatique en cours"
        MonitorGaveUp     = "Surveillance des casques : ARRETEE - trop de redemarrages, redemarrez l'application (00)"
        # --- Capture d'une image complete pour concevoir une vue scrcpy (console + POST /api/headset-screen-frame) ---
        FrameMenuEntry    = "8. Capturer une image plein ecran (pour concevoir une vue de capture)"
        FramePickHeadset  = "ID du casque (0 pour revenir)"
        FrameCapturing    = "Capture d'une image complete de '{0}' avec scrcpy (quelques secondes)..."
        FrameSaved        = "Image enregistree : {0} ({1} x {2} px, via {3}). Les valeurs de crop (l:h:x:y) sont dans ces pixels."
        FrameFailed       = "Echec de la capture d'image : {0}"

        # --- Frequence d'affichage forcee (console + POST /api/headset-settings/apply) ---
        RefreshMenuEntry   = "9. Forcer la frequence d'affichage d'un casque (Meta Quest)"
        RefreshPickHeadset = "ID du casque (0 pour revenir)"
        RefreshCurrent     = "Frequence forcee actuelle de {0} : {1}"
        RefreshPickRate    = "Choisissez une frequence (numero, 0 pour revenir)"
        RefreshApplied     = "Frequence de {0} forcee a {1} Hz (jusqu'au prochain redemarrage)."
        RefreshFailed      = "Impossible de regler la frequence : {0}"
    }

    # ==========================================
    # Identite basee sur le numero de serie + detection reseau
    # NOTE : regroupe sous une seule cle de premier niveau, pour la meme raison que
    # Kiosk plus bas - Import-PowerShellDataFile impose une limite stricte de 500
    # paires cle/valeur par table de hachage. Utiliser $msg.Discovery.*
    # ==========================================
    Binaries = @{
        MissingTitle   = "Fichier programme manquant : {0}"
        MissingPath    = "Attendu a : {0}"
        OptDownload    = "[1] Le telecharger sur internet : la version de cette release, ou la derniere (defaut)"
        OptPath        = "[2] Choisir le chemin d'une copie existante"
        OptStop        = "[3] Arreter l'application"
        Choice         = "Votre choix (Entree = 1)"
        Downloading    = "Telechargement de {0} - patientez..."
        DownloadOk     = "{0} {1} installe dans {2}"
        DownloadFailed = "Echec du telechargement : {0}"
        AskPath        = "Dossier (ou exe) d'une copie existante de {0}"
        PathInvalid    = "Inutilisable : {0} introuvable a cet endroit."
        CopyFailed     = "Copie du dossier impossible : {0}"
        Copied         = "Copie dans {0}"
        NoDownload     = "Aucune source de telechargement pour {0}."
        Stopping       = "Application arretee a la demande de l'operateur."
        NonInteractive = "Fichier(s) programme manquant(s) et pas de console pour demander : arret."
        StillMissing   = "Fichier(s) programme toujours manquant(s) apres la reparation : arret."
        FfprobeMissing = "ffprobe.exe introuvable a cote de ffmpeg ({0}). Facultatif ; il vient avec le telechargement de ffmpeg."
    }
    Discovery = @{
        # --- Set-HeadsetIdentity ---
        IdentityMoved         = "Casque '{0}' deplace : {1} -> {2} (source : {3})"
        IdentityReleased      = "Le casque '{0}' libere l'adresse {1} : elle est maintenant utilisee par le numero de serie {2} (source : {3}). Adresse passee a inconnue."
        IdentityAdopted       = "Le casque '{0}' a adopte le numero de serie {1} sur {2} (source : {3})"
        IdentityUnknownSerial = "Numero de serie inconnu {0} detecte sur {1} (source : {2}) - non ajoute."
        UnknownIpPoolEmpty    = "Plus d'adresse de reserve disponible entre 127.0.0.2 et 127.0.0.254 ; reutilisation de 127.0.0.254."
        IpUnknownLabel        = "IP inconnue"
        IpInvalid             = "Adresse IP invalide : {0}"
        # --- Detection automatique sur le reseau ---
        SweepStart            = "Detection de casques : analyse de {0}..."
        SweepDone             = "Detection de casques : {0} appareil(s) trouve(s) en {1}s."
        SweepModes            = "Detection de casques : classique={0}, TLS={1} (services mDNS : {2}), balayage en {3} ms."
        SweepFailed           = "Echec de la detection de casques : {0}"
        Found                 = "Detection de casques : {0} ({1}) sur {2}"
        UnknownDevice         = "Detection de casques : appareil inconnu {0} ({1}) sur {2} - en attente de l'operateur."
        Forgotten             = "Detection de casques : le numero de serie {0} ne sera plus jamais propose."
        Disabled              = "La detection de casques sur le reseau est desactivee."
        NoPending             = "Aucun appareil detecte en attente."
        # --- Sous-menu console ---
        MenuTitle             = "=== APPAREILS DETECTES ==="
        MenuActions           = "[numero] selectionner un appareil  |  [R] Actualiser  |  [0] Retour"
        MenuDeviceActions     = "[A] Ajouter a la liste  |  [F] Oublier definitivement  |  [0] Retour"
        PromptName            = "Nom de ce casque (lettres, chiffres, espaces, tirets)"
        AddedOk               = "Casque '{0}' ajoute."
        AddFailed             = "Echec de l'ajout du casque : {0}"
        ForgetConfirm         = "Oublier definitivement l'appareil {0} ? Il ne sera plus jamais propose. [O/N]"
    }
    HeadsetAdding = "Ajout d'un nouveau casque : {0} ({1})"
    HeadsetFieldUpdated = "Champ '{0}' mis a jour pour l'ID {1} avec la valeur '{2}'"
    HeadsetFieldNotExist = "Erreur : Le champ '{0}' n'existe pas dans la liste."
    HeadsetIdNotFound = "Erreur : Aucun casque trouve avec l'ID {0}."
    HeadsetRemoved = "Le casque avec l'ID {0} {1} a ete supprime."
    HeadsetsSaved = "Les casques ont ete reorganises et enregistres dans '{0}'."

    # ==========================================
    # headsets_monitoring.ps1
    # ==========================================
    JobNotFound = "Job {0} introuvable -- Pas besoin de l'arreter"
    JobCannotBeStopped = "Le job {0} ne peut pas etre arrete"
    JobStopped = "Job {0} [ID {1}] arrete"
    JobStarting = "Demarrage du job {0} (cycle {1})"
    DebugConfigFilePath = "ConfigFilePath : {0}"
    DebugKnownHeadsetsPath = "knownHeadsetsFilePath : {0}"
    DebugKnownHeadsetsInfosPath = "knownHeadsetsInfosFilePath : {0}"
    CheckingHeadsets = "Verification pour {0} casques"
    UpdatingSerialNumber = "Mise a jour du numero de serie pour {0} ({1}) vers {2}"
    InstalledAppsCacheUpdated = "Cache des applis installees mis a jour pour {0} ({1} applis)"
    InstalledAppsCacheFailed  = "Echec de la mise a jour du cache des applis pour {0}: {1}"
    UpdatingModel = "Mise a jour du modele pour {0} ({1}) vers {2}"
    JobInfoCollected = "JOB - Infos detaillees collectees pour {0} casques"
    JobRestartsIn = "JOB {0} - Redemarrage dans {1} sec"
    BatteryPowerState    = "Etat d'alimentation batterie pour {0} : {1}"
    BatteryTimeEstimate  = "Estimation batterie pour {0} : {1} min ({2})"
    AdbInfoFailed = "Impossible de recuperer les infos ADB pour {0} : {1}"
    AppDisplayNameResolved = "MetaMetadata : nom resolu '{0}' -> '{1}'"
    AppDisplayNameNotFound = "MetaMetadata : aucune entree pour '{0}', mis en cache tel quel"

    # ==========================================
    # network_scanner.ps1
    # ==========================================
    ScanConnecting = "Connexion a {0}..."
    ScanConnected = "Connecte a {0} -- Modele : {1}, Numero de serie : {2}"
    ScanConnectionFailed = "Echec de connexion a {0} -- Ignore."
    ScanAddingHeadset = "Ajout du casque : {0} ({1}) - Modele : {2}, N/S : {3}"
    ScanStarting = "Scan de {0} adresses IP sur le port {1}"
    NetworkWaitTitle = "Aucune adresse IP reseau valide detectee sur les interfaces reseau."
    NetworkWaitBypassHint = "En attente d'une adresse IP valide (DHCP)... Appuyez sur une touche pour ignorer cette verification."
    NetworkWaitWaiting = "En attente d'une adresse IP reseau valide"
    NetworkWaitFound = "Adresse IP reseau valide detectee : {0} ({1})"
    NetworkWaitBypassed = "Attente reseau ignoree par l'utilisateur - poursuite du demarrage sans adresse IP confirmee."

    # ==========================================
    # scrcpy_launcher.ps1
    # ==========================================
    AdbPortNotResponding = "Le port ADB {0} ne repond pas => Connectez d'abord le casque en USB et/ou lancez l'application Oculus Wifi ADB"

    # ==========================================
    # console_manager.ps1 (additional)
    # ==========================================
    InvalidIDModification = "ID invalide pour la modification : {0}"
    InvalidOptionAdd = "Option invalide saisie dans le menu d'ajout."
    InvalidFieldNumberEntered = "Numero de champ invalide saisi : {0}"
    # SubMenu LaunchApp
    LaunchAppTitle = "=== LANCER UNE APP SUR UN CASQUE ==="
    LaunchAppSelectHeadset = "Etape 1 - Selectionnez un casque :"
    LaunchAppSelectApp = "Etape 2 - Selectionnez une app (ou [F<n>] pour favori, [0] pour revenir) :"
    LaunchAppFavorites = "--- FAVORIS ---"
    LaunchAppAllApps = "--- TOUTES LES APPS ---"
    LaunchAppLaunching = "Lancement de '{0}' sur {1}..."
    LaunchAppSuccess = "Application lancee avec succes."
    LaunchAppFailed = "Echec du lancement de l'application."
    LaunchAppFavAdded = "'{0}' ajoute aux favoris."
    LaunchAppFavRemoved = "'{0}' retire des favoris."
    LaunchAppFavAlready = "'{0}' est deja dans les favoris."
    LaunchAppNoHeadsets = "Aucun casque connu. Ajoutez un casque d'abord."
    LaunchAppLoadingApps = "Chargement des apps installees sur {0}..."
    LaunchAppNoApps = "Aucune app trouvee sur le casque."
    LaunchAppInvalidChoice = "Choix invalide : {0}"
    InvalidBoolValueField = "Valeur invalide pour le champ boolean '{0}' : {1}"
    FolderNotExist = "Le chemin du dossier n'existe pas ou n'est pas un dossier : {0}"

    # ==========================================
    # restream.ps1
    # ==========================================
    MediaMtxNotEnabled = "Le restream est desactive dans la config (mediamtx.enabled = false)"
    MediaMtxNotFound = "mediamtx.exe introuvable a : {0}"
    MediaMtxAlreadyRunning = "MediaMtx est deja en cours d'execution (PID : {0})"
    MediaMtxStarting = "Demarrage du serveur de restream mediamtx..."
    MediaMtxStarted = "MediaMtx demarre avec succes (PID : {0})"
    MediaMtxStartFailed = "Impossible de demarrer mediamtx : {0}"
    MediaMtxStopped = "MediaMtx arrete"
    MediaMtxStopFailed = "Impossible d'arreter mediamtx : {0}"
    MediaMtxApiNotReachable = "API mediamtx inaccessible a {0} - nouvelle tentative au prochain cycle"
    MediaMtxPathAdded = "Chemin de restream ajoute pour {0} : {1}"
    MediaMtxPathRemoved = "Chemin de restream supprime : {0}"
    MediaMtxPathSyncFailed = "Echec de la synchronisation du chemin de restream pour {0} : {1}"
    MediaMtxFfmpegNotFound = "ffmpeg.exe introuvable a {0} - capture de restream indisponible"
    MediaMtxFirewallRuleCreating = "Creation des regles pare-feu pour mediamtx (RTSP:{0}, HLS:{1})"
    MediaMtxFirewallRuleExists = "Les regles pare-feu mediamtx existent deja et sont correctement configurees"
    MediaMtxFirewallRuleUpdating = "Les ports mediamtx ont change dans la config - suppression des anciennes regles et recreation"
    MediaMtxFirewallRuleFailed = "Impossible de gerer les regles pare-feu mediamtx : {0}"
    WebServerFirewallRuleCreating = "Creation de la regle pare-feu pour le serveur web sur le port {0}"
    WebServerFirewallRuleExists = "La regle pare-feu du serveur web existe deja et est correctement configuree"
    WebServerFirewallRuleFailed = "Impossible de gerer la regle pare-feu du serveur web : {0}"
    WebServerUrlAclRegistering = "Enregistrement de l'ACL HTTP pour le serveur web sur le port {0} (autorisation de binding sans admin)"
    WebServerUrlAclExists = "L'ACL HTTP du serveur web est deja enregistree pour le port {0}"
    WebServerUrlAclFailed = "Echec de l'enregistrement de l'ACL HTTP du serveur web : {0}"

    # timer.ps1

    # WiFi networks store


    # Controle des doublons lors de l'ajout d'un reseau

    # Copie des parametres WiFi de l'ordinateur hote

    # adb_device_settings.ps1 - parametres du casque
    SettingSoundLevel       = "Reglage du volume sonore a {0}% sur {1}"
    SettingBrightness       = "Reglage de la luminosite a {0}% sur {1}"
    SettingGuardianMode    = "Mode guardian defini a {0} sur {1}"
    HeadsetSettingApplied  = "Parametre applique avec succes sur {0}"
    HeadsetSettingFailed   = "Echec de l'application du parametre sur {0}"
    BlockingUpdates        = "Blocage des mises a jour sur {0}"
    UnblockingUpdates      = "Deblocage des mises a jour sur {0}"
    UpdateBlockApplied     = "Parametre de blocage applique sur {0}"
    UpdateBlockFailed      = "Echec du parametre de blocage sur {0}"
    StorageInfoQuery       = "Recuperation des infos de stockage sur {0}"
    StorageInfoResult      = "Stockage sur {0} : {1} Go total, {2} Go utilises, {3} Go libres ({4}% utilise)"
    StorageInfoError       = "Impossible de lire les infos de stockage pour {0}"

    # ==========================================
    # utils.ps1 - surveillance de l'ordinateur
    # ==========================================
    ComputerMonitoringUpdated = "Instantane de surveillance de l'ordinateur mis a jour."
    ComputerMonitoringSkipped = "Surveillance ordinateur ignoree (pas encore due)."

    # ==========================================
    # video_quality_automation.ps1
    # ==========================================
    QualityMonitoring          = "  Q. Automatisation Qualite Video (VQR / VQO) "

    # ==========================================
    # Resolution de conflits de port (Resolve-PortConflict)
    # ==========================================
    PortConflictHeader         = "CONFLIT DE PORT - {0}"
    PortConflictDetails        = "Le port {0}/{1} est utilise par {2} (PID {3})"
    PortConflictPath           = "Chemin : {0}"
    PortMenuIncrement          = "[1] Incrementer le port vers {0}"
    PortMenuManual             = "[2] Definir un nouveau port manuellement"
    PortMenuKill               = "[3] Tuer le processus et conserver le port {0}"
    PortAdbMenuKill            = "[1] Tuer le processus (PID {0}) et conserver le port {1}"
    PortAdbMenuSkip            = "[2] Ignorer et continuer"
    PortPromptDefault          = "  Choix [1] : "
    PortKillFailed             = "Impossible de tuer le PID {0} : {1}"
    PortKillSucceeded          = "Processus PID {0} termine."
    PortKillNeedsAdmin         = "Tuer le PID {0} ({1}) necessite les droits admin. Une invite UAC va apparaitre."
    PortChanged                = "{0} : port modifie de {1} a {2}."
    PortNoFreeInPool           = "Aucun port libre dans la plage ({0}-{1}). Veuillez en entrer un manuellement."
    PortAllClear               = "Tous les ports requis sont disponibles."

    # ==========================================
    # Ecrans Kiosk (console_manager.ps1 - Show-SubMenu-KioskScreens)
    # NOTE : imbrique sous une seule cle de premier niveau expres.
    # Import-PowerShellDataFile impose une limite stricte de 500 paires
    # cle/valeur par hashtable litterale ; la table de premier niveau de
    # en-US.psd1 etait deja proche de cette limite, donc toutes les chaines
    # Kiosk vivent sous $msg.Kiosk.* plutot que des cles plates.
    # ==========================================
    Kiosk = @{
        ScreensTitle        = "=== ECRANS KIOSK ==="
        NoKiosksFound       = "Aucun ecran kiosk enregistre pour le moment."
        StatusOK            = "OK"
        StatusCdpClosed     = "Joignable, CDP ferme"
        StatusUnreachable   = "Injoignable"
        MenuAdd             = "  A. Ajouter un kiosk manuellement"
        MenuScan            = "  S. Scanner le reseau pour trouver des kiosks"
        MenuSelectRow       = "  [1-{0}]. Gerer un kiosk"
        MenuBack            = "  0. Retour au menu principal"
        Selected            = "Selectionne"
        ActionPush          = "  P. Envoyer une URL"
        ActionEdit          = "  E. Modifier (Nom/IP/Port)"
        ActionInfo          = "  I. Infos machine (kiosks avances)"
        ActionReboot        = "  R. Redemarrer le PC kiosk (kiosks avances)"
        ActionShutdown      = "  H. Eteindre le PC kiosk (kiosks avances)"
        ActionDelete        = "  D. Supprimer"
        ActionCancel        = "  0. Annuler"
        PushUrlPrompt       = "Entrez l'URL a envoyer (ou W pour un mur de casques personnalise, S pour un flux OBS en direct) : "
        ExternalStreamsHeader      = "Flux externes en direct (OBS en WHIP) :"
        ExternalStreamsNone        = "Aucun flux externe en direct. Dans OBS : Parametres > Stream, Service WHIP, Serveur http://<ce PC>:<port WebRTC>/<nom>/whip"
        ExternalStreamsPick        = "Numero du flux a envoyer (vide = annuler)"
        ExternalStreamsUnavailable = "Les flux externes ne sont pas disponibles ({0})."
        PushWallIdsPrompt   = "IDs des casques dans l'ordre d'affichage, separes par des virgules (vide = tous) : "
        LocalhostWarning    = "Cette URL utilise 'localhost', qui pointe vers l'ecran kiosk lui-meme, pas vers ce PC. URL suggeree : {0}"
        LocalhostConfirm    = "Utiliser l'URL suggeree a la place ? (O/N) : "
        PushCancelled       = "Envoi annule."
        PushSuccess         = "URL envoyee avec succes au kiosk {0}."
        PushFailed          = "Echec de l'envoi de l'URL au kiosk {0} : {1}"
        EditFieldName       = "1. Nom"
        EditFieldIP         = "2. Adresse IP"
        EditFieldPort       = "3. Port"
        EditFieldPrompt     = "Selectionnez le champ a modifier"
        EditNewValuePrompt  = "Entrez la nouvelle valeur pour {0} (actuelle : {1}) : "
        EditSuccess         = "Kiosk {0} mis a jour."
        DeleteConfirm       = "Supprimer le kiosk '{0}' ? (O/N) : "
        DeleteSuccess       = "Kiosk '{0}' supprime."
        DeleteCancelled     = "Suppression annulee."
        AddIPPrompt         = "Adresse IP du kiosk (obligatoire) : "
        AddIPInvalid        = "L'adresse IP est obligatoire. Annulation."
        AddNamePrompt       = "Nom du kiosk (optionnel, par defaut l'IP) : "
        AddPortPrompt       = "Port du kiosk (par defaut 9222) : "
        AddPortInvalid      = "Numero de port invalide. Utilisation du port par defaut 9222."
        AddSuccess          = "Kiosk '{0}' ajoute."
        InvalidChoice       = "Choix invalide."
        ScanTitle           = "=== SCAN RESEAU POUR KIOSKS ==="
        ScanNoNetworks      = "Aucun reseau prive detecte."
        ScanSelectInterface = "Selectionnez une interface reseau (1-{0}) : "
        ScanScanning        = "Scan du reseau {0} pour trouver des ecrans kiosk..."
        ScanNoneFound       = "Aucun ecran kiosk detecte sur le reseau."
        ScanResultsHeader   = "Appareils detectes :"
        ScanAlreadyAdded    = "(deja ajoute)"
        ScanSelectPrompt    = "Entrez les numeros des appareils a ajouter (ex : 1,3,5) : "
        ScanNoneSelected    = "Aucun appareil selectionne."
        ScanConfirm         = "Confirmer l'ajout de ces kiosks ? (O/N) : "
        ScanCancelled       = "Ajout annule."
        ScanNamePrompt      = "Nom convivial pour {0} (optionnel) : "
        ScanAddSuccess      = "Kiosk(s) ajoute(s) avec succes."
        ScanColumnDevice    = "Machine"

        # Kiosks avances (Start-KioskAgent.ps1 / Start-KioskAgent-Linux.sh).
        # Un kiosk basique (v1) ne se signale jamais : ces champs restent vides.
        AgentBadge          = "[v2]"
        AgentNone           = "Ce kiosk utilise le lanceur basique et ne remonte aucune information machine."
        AgentNoneHint       = "Lancez Start-KioskAgent sur le PC kiosk pour activer les infos machine et le controle d'alimentation a distance."
        AgentStale          = "ATTENTION : ce kiosk ne se signale plus - les valeurs ci-dessous peuvent etre obsoletes."
        InfoTitle           = "=== INFOS MACHINE DU KIOSK : {0} ==="
        InfoComputer        = "Nom machine   : {0}"
        InfoOS              = "Systeme       : {0}"
        InfoLink            = "Lien reseau   : {0}"
        InfoBrowser         = "Navigateur    : {0}"
        InfoAgent           = "Version agent : {0}"
        InfoUptime          = "Duree agent   : {0}"
        InfoLastReport      = "Dernier envoi : {0}"
        InfoCurrentUrl      = "Affiche       : {0}"
        PowerNotAdvanced    = "Le kiosk '{0}' n'utilise pas le lanceur avance - controle d'alimentation indisponible."
        PowerRebootConfirm  = "REDEMARRER le PC kiosk '{0}' ? (O/N) : "
        PowerShutdownConfirm = "ETEINDRE le PC kiosk '{0}' ? Il ne pourra etre rallume que physiquement. (O/N) : "
        PowerCancelled      = "Action d'alimentation annulee."
        PowerSent           = "Action '{0}' envoyee au kiosk '{1}'."
        PowerFailed         = "Echec de l'action '{0}' pour le kiosk '{1}' : {2}"
    }

    # ==========================================
    # Page DIAG du casque et transport USB prioritaire. Groupe imbrique pour la
    # meme raison que Kiosk / Discovery : la table de premier niveau est a la
    # limite de 500 cles. Utiliser Get-MessageString -Key 'Diag.X'.
    # ==========================================
    Diag = @{
        FallbackToWifi    = "Transport USB perdu pour {0} - nouvel essai en WiFi ({1})."
        ScrcpyCableLost   = "Cable USB retire pour {0} - la capture repasse en WiFi."
        ScrcpySwitchToUsb = "Cable USB detecte pour {0} - la capture passe du WiFi a l'USB."
    }

    # ==========================================
    # Fusion des yeux : les deux lentilles assemblees en une seule vue (oeil M, ADR-0025).
    # Groupe imbrique : la table de premier niveau est a la limite de 500 cles.
    # ==========================================
    EyeMerge = @{
        EyeMergedLabel     = "Fusionne (deux yeux)"
        NotSupported       = "Le modele '{0}' n'a pas de calibration de fusion active - l'oeil droit est utilise."
        Title              = "Fusion des yeux - modele {0}"
        StatusNone         = "Etat : non calibre"
        StatusEnabled      = "Etat : calibre, ACTIVE"
        StatusDisabled     = "Etat : calibre, desactive"
        CalibrationLine    = "Calibration : angle {0} deg, decalage {1},{2}, score {3}, canevas {4}x{5}, {6}"
        OptCalibrate       = "Calibrer maintenant avec ce casque"
        OptToggle          = "Activer / desactiver la vue fusionnee pour ce modele"
        OptExport          = "Afficher la calibration partageable (aussi copiee dans le presse-papiers)"
        OptImportClipboard = "Importer une calibration depuis le presse-papiers"
        OptImportFile      = "Importer une calibration depuis un fichier"
        OptViewCrop        = "Definir ou reinitialiser le cadrage fusionne d'une vue"
        CalibrateHint      = "Posez le casque a plat et immobile dans l'environnement d'accueil, face a un paysage lointain, sans fenetre proche des yeux."
        CalibrateRunning   = "Capture et mesure en cours (environ 6 secondes)..."
        CalibrateOk        = "Calibration enregistree : angle {0} deg, decalage {1},{2}, score {3}. Apercu : {4}"
        CalibrateFailed    = "Echec de la calibration : {0}"
        ExportCopied       = "Extrait copie dans le presse-papiers."
        ImportOk           = "Calibration importee pour le modele '{0}' ({1} cadrage(s) de vue applique(s))."
        ImportFailed       = "Echec de l'import : {0}"
        ImportFilePrompt   = "Chemin du fichier de l'extrait"
        ImportCropsPrompt  = "Appliquer aussi les cadrages fusionnes partages ? (O/N)"
        ViewPrompt         = "Numero de la vue"
        CropLine           = "  {0}. {1,-12} {2} {3}"
        CropAuto           = "(automatique)"
        CropPrompt         = "Cadrage fusionne l:h:x:y sur le canevas fusionne, A = automatique, Entree = annuler"
        CropSaved          = "Cadrage fusionne de la vue '{0}' enregistre."
        CropInvalid        = "Attendu l:h:x:y (quatre nombres entiers) ou A."
        OptViewDepth       = "Profondeur de fusion d'une vue (loin, ou une distance en metres)"
        OptBaseEye         = "Oeil principal d'une vue (basculer G/D)"
        DepthLine          = " [{0}] {1,-14} {2}"
        DepthFar           = "loin"
        DepthPrompt        = "Profondeur en metres (0.3 a 100, ex. 0.75), F = loin"
        DepthInvalid       = "Attendu une distance entre 0.3 et 100 metres, ou F."
        DepthSaved         = "Profondeur de fusion de la vue '{0}' enregistree - les flux fusionnes redemarrent avec."
        BaseEyeSaved       = "L'oeil principal de la vue '{0}' est maintenant {1} - les flux fusionnes redemarrent avec."
        NoModel            = "Ce casque n'a pas encore de modele connu - il doit etre connecte au moins une fois."
        Toggled            = "La vue fusionnee de '{0}' est maintenant {1}."
        TransparentOption  = "Transparent hors des lentilles pour la vue '{0}' (pages web / OBS) : {1}"
        TransparentToggled = "Transparent hors des lentilles pour la vue '{0}' de '{1}' : {2}."
        TransparentNoView  = "La vue '{0}' n'est pas definie pour le modele '{1}' dans config.json - elle ne peut pas porter l'option."
        FpsSetTo30         = "Vue fusionnee : frequence reglee a 30 i/s (fusionner les deux yeux coute du CPU proportionnellement a la frequence)."
        FpsWarning         = "Vue fusionnee a {0} i/s : fusionner les deux yeux coute du CPU proportionnellement a la frequence, par casque. 30 i/s est recommande."
        FpsConfirm         = "Garder cette frequence malgre tout ? (O/N)"
        IpdLine            = "Position des lentilles : travail sur {0} mm (le casque est a {1} mm, {2})"
        OptIpd             = "Position des lentilles (IPD) : choisir la position a calibrer / regler, ou la detecter a nouveau"
        IpdCurrent         = "Position des lentilles du casque : {0} mm ({1})"
        IpdPrompt          = "Numero de position a imposer, A = detecter depuis le casque, Entree = annuler"
        IpdSet             = "Position des lentilles reglee sur {0} mm (maintenue jusqu au prochain deplacement des lentilles)."
        IpdAutoOk          = "Position des lentilles detectee depuis le casque : {0} mm."
        IpdAutoFailed      = "Impossible de lire la position des lentilles du casque ({0})."
        CalibrateFramesPrompt = "Images a capturer, 1 a 5 (3 est ideal : regardez doucement en haut, en bas, a gauche, a droite entre elles ; Entree = 1)"
    }
    # Menu console du benchmark de flux (stream_benchmark.ps1, Show-SubMenu-Benchmark).
    # Groupe imbrique : la table de premier niveau est a la limite de 500 cles. Utiliser $msg.Benchmark.X.
    Benchmark = @{
        Title          = "=== Benchmark de flux ==="
        Intro          = "Mesure le CPU, chaque GPU et la memoire pour chaque option de capture d'UN casque, ainsi que les images reellement livrees par le flux."
        PickHeadset    = "Choisir le casque a tester (Q = retour)"
        NotReady       = "Le casque '{0}' n'est pas joignable (ping {1}, ADB {2}) - il doit etre allume, avec ADB en USB ou en WiFi."
        AlreadyRunning = "Un benchmark est deja en cours."
        MenuRun        = "[1] Lancer un benchmark"
        MenuReco       = "[R] Recommandations"
        MenuClear      = "[X] Effacer les resultats enregistres"
        MenuBack       = "[0] Retour"
        HintSingle     = "Numero (Entree = defaut *)"
        HintMulti      = "Numeros separes par des virgules (Entree = defauts *)"
        ValuesLine     = "Valeurs proposees : {0}   (defaut : {1})"
        HintValueSingle = "Valeur (Entree = defaut)"
        HintValueMulti = "Valeurs separees par des virgules (Entree = defaut)"
        ModelLine      = "Modele du dernier benchmark : {0}"
        ModelPrompt    = "Entree = ce modele, ou saisir l'ID d'un casque pour utiliser son modele"
        EncCpu         = "CPU (logiciel)"
        PromptEncodings = "Encodage (CPU et/ou cartes graphiques)"
        PromptCodecs   = "Codec de re-encodage"
        PromptBitrates = "Debit de capture (Mb/s)"
        PromptFps      = "Cadence (FPS)"
        PromptEyes     = "Oeil"
        PromptView     = "Vue"
        PromptReencode = "Debit de re-encodage (Mb/s)"
        PromptReencodeFps = "FPS de re-encodage (les valeurs au-dessus des FPS de capture sont ignorees)"
        PromptStreams  = "Captures paralleles du meme casque, maximum (simule plusieurs casques ; debit total de capture plafonne a {0} Mb/s)"
        SecGeneral     = "General - s'applique a tous les tests"
        SecCapture     = "Capture du casque - scrcpy"
        SecReencode    = "Re-encodage et diffusion - ffmpeg (remplace sans redemarrer la capture)"
        ConfigTag      = "(configuration actuelle)"
        CurrentLine    = "Configuration actuelle : {0}"
        EstimateCaptures = "{0} capture(s) ; dans une capture, seul ffmpeg est remplace :"
        ScenarioLine   = "Scenario : {0}, {1}, {2} fps, {3} Mb/s - re-encodage {4} fps, {5} Mb/s, {6} {7}"
        ScenarioPick   = "[1-{0}] prendre une proposition comme scenario, [A] appliquer le scenario a la configuration globale, Entree = retour"
        NoChange       = "Rien a changer : la configuration utilise deja ces reglages."
        PromptMaxSize  = "Taille max de capture en px (0 = native)"
        EyeSingle      = "Un seul oeil"
        EyeMerged      = "Yeux fusionnes"
        NativeSize     = "0 (native)"
        PlanFailed     = "Impossible de construire la liste de tests : {0}"
        NeedBenchmark  = "Veuillez d'abord lancer un benchmark."
        RecoHeadsets   = "Nombre de casques diffuses en meme temps (Entree = 1)"
        RecoMaxCpu     = "CPU max % (Entree = {0})"
        RecoMaxGpu     = "GPU max % (Entree = {0})"
        EstHeader      = "Estimation pour {0} casque(s) du modele '{1}'"
        Ok             = "OK"
        Over           = "DEPASSE"
        EstResource    = "  {0} : {1}% prevu, limite {2}% - {3}"
        EstRam         = "  Memoire : {0} Go"
        EstMax         = "  Casques max sous les limites : {0}"
        EstWifi        = "  Trafic de capture (WiFi) au total : {0} Mb/s, re-encodage par spectateur : {1} Mb/s"
        EstMeasured    = "  Ces reglages exacts ont ete mesures."
        EstInterpolated = "  FPS / debit interpoles entre des valeurs mesurees."
        NoProposal     = "Aucune configuration mesuree ne respecte ces limites."
        ProposalsHeader = "Propositions"
        ProposalLine   = "      {0}  CPU {1}%  {2}  RAM {3} Go  casques max {4}"
        ProposalPick   = "Appliquer une proposition [1-{0}] (Entree = aucune)"
        NoHeadsetOfModel = "Aucun casque enregistre du modele '{0}'."
        WhichHeadsets  = "ID des casques a modifier, separes par des virgules (Entree = tous)"
        Changes        = "Modifications :"
        ApplyConfirm   = "Appliquer ces modifications ? (O/N)"
        Applied        = "Reglages appliques."
        ApplyFailed    = "Application impossible : {0}"
        ClearConfirm   = "Supprimer les resultats de benchmark enregistres de '{0}' ? (O/N)"
        Cleared        = "Resultats enregistres de '{0}' supprimes."
        ClearFailed    = "Suppression des resultats impossible."
        MeasureChoice  = " Duree de mesure par test : [1] 10 s   [2] 20 s   [3] 40 s   (Entree = 20 s)"
        Estimate       = "{0} test(s) sur '{1}', duree estimee {2}."
        StopWarning    = "Tous les flux en cours ({0}) seront deconnectes pendant le benchmark puis redemarres ensuite."
        Confirm        = "Lancer le benchmark ? (O/N)"
        CancelHint     = "Appuyer sur Q pour annuler (le test en cours est arrete et les flux redemarrent)."
        Cancelling     = "Annulation - arret du test en cours..."
        Progress       = "Test {0}/{1} - {2} - {3} - environ {4} restant"
        Finished       = "Benchmark {0} : {1} resultat(s)."
        Failed         = "Echec du benchmark : {0}"
        ExportPrompt   = "Exporter les resultats en CSV ? (O/N)"
        Exported       = "Resultats enregistres dans {0}"
        NoResult       = "Aucun resultat de benchmark a afficher."
        MenuParallel   = "[P] Verification en parallele (meme flux sur plusieurs casques)"
        MenuParallelLast = "[L] Afficher la derniere verification en parallele"
        PromptSet      = "Jeu de tests"
        SetTypical     = "[1] Tests typiques (matrice tailles x 1/2/4 captures sur tous les encodeurs et les deux codecs + un changement a la fois - le plus precis, environ une heure)"
        SetQuick       = "[2] Typique (rapide) (matrice tailles x 1/2/4 captures sur l'encodeur configure, autres encodeurs a 1 capture + un changement a la fois)"
        SetCustom      = "[3] Grille personnalisee"
        SetChoice      = "Choix (Entree = 2)"
        ModeModel      = "Mode : modele (toute combinaison est predite)"
        ModeMeasured   = "Mode : valeurs mesurees uniquement"
        ModelHeader    = "Modele (points mesures et erreur d'ajustement par ressource) :"
        ModelFamily    = "  {0} : {1} point(s){2}, erreur CPU {3}, erreur GPU {4}"
        ModelMerged    = ", fusionne"
        EstResourceBand = "  {0} : {1}% +/- {2}% (limite {3}%) {4}"
        EstPicture     = "  Image : {0} x {1} px"
        WarnRange      = "  Attention : hors de la plage mesuree - extrapole, lancez un benchmark qui la couvre."
        WarnFps        = "  Attention : la cadence est tombee sous 90% de la cible a cette charge pendant les tests."
        WarnCap        = "  Limite de sessions NVENC : {0}"
        ProposalLineBand = "      {0}  CPU {1}% +/- {2}%  {3}  RAM {4} Go  casques max {5}"
        ParTitle       = "=== Verification en parallele ==="
        ParNoneReady   = "Aucun casque n'est pret (ping et ADB doivent tous deux repondre)."
        ParWhich       = "ID des casques a diffuser, separes par des virgules (Entree = tous les casques prets)"
        ParDefaults    = "Reglages : encodage {0}, codec {1}, {2} FPS, capture {3} Mb/s"
        ParCustomize   = "Entree = ces reglages, C = les modifier"
        ParAskEncoding = "Encodage cpu ou gpu:N (Entree = {0})"
        ParAskCodec    = "Codec h264 ou h265 (Entree = {0})"
        ParAskFps      = "Cadence (Entree = {0})"
        ParAskMbps     = "Debit de capture en Mb/s (Entree = {0})"
        ParEstimate    = "{0} casque(s) vont diffuser en meme temps."
        ParConfirm     = "Lancer la verification en parallele ? (O/N)"
        ParProgress    = "Casque {0}/{1} - {2}"
        ParNoResult    = "Aucune verification en parallele enregistree."
        ParSettingsLine = "Verification en parallele : encodage {0}, codec {1}, {2} FPS, {3} Mb/s, re-encodage {4} Mb/s ({5})"
        ParWholeCpu    = "CPU du PC entier pendant la verification : {0}%"
        ParNotStarted  = "le flux n'a pas demarre"
        ParRatioHint   = "Rapport 1.0 = le modele tient ; au-dessus d'environ 1.2 = les flux en parallele coutent plus que prevu."
    }

    # Groups moved out of the top level (S1-5): the top-level hashtable is capped at 500 keys.
    Scrcpy = @{
        StartRequested = "Demarrage de la capture de {0} demande au moniteur."
        OptionsTitle = "== OPTIONS SCRCPY PAR CASQUE =="
        OptionsSelectHeadset = "Selectionnez un ID de casque pour editer ses options scrcpy (0 pour revenir)"
        OptionsCurrentProfile = "Profil actuel : {0} -> Oeil:{1} | Audio:{2} | FPS:{3} | Debit:{4}M"
        OptionsMenu = "[1] Oeil  [2] Audio  [3] FPS max  [4] Debit (Mbps)  [0] Retour"
        OptEyeLabel = "Oeil"
        OptAudioLabel = "Audio"
        OptFPSLabel = "FPS max"
        OptBitrateLabel = "Debit (Mbps)"
        OptTableHeader = "Option           : Valeur actuelle"
        OptionsEnterOption = "Option"
        OptionsEye = "Oeil (L=Gauche / R=Droit / M=Fusion des deux yeux), actuel : {0}"
        OptionsAudio = "Audio (D=Dupliquer / N=Pas d'audio), actuel : {0}"
        OptionsFPS = "FPS max (nombre), actuel : {0}"
        OptionsBitrate = "Debit en Mbps (nombre), actuel : {0}"
        OptionsSaved = "Profil sauvegarde pour {0} : {1}"
        OptionsInvalidEye = "Cote d'oeil invalide. Entrez L, R ou M."
        OptionsInvalidAudio = "Mode audio invalide. Entrez D ou N."
        OptionsInvalidNumber = "Valeur invalide. Entrez un entier positif."
        ProcessesFound = "{0} processus scrcpy trouves"
        ProcessChecking = "Verification du processus scrcpy ID {0} au chemin {1}"
        ProcessCmdLine = "Processus scrcpy trouve avec la ligne de commande : {0}"
        LookingFor = "Recherche de l'adresse IP : {0} et du port ADB : {1}"
        RunningFor = "scrcpy est en cours d'execution pour {0} ({1})"
        CheckingAdb = "Verification de la connexion ADB pour {0}"
        ExecError = "Erreur lors de l'execution : {0}"
        ModelDetected = "Modele detecte : {0}"
        ModelUnknown = "Modele non reconnu, aucun recadrage applique."
        InvalidProfile = "Profil scrcpy invalide '{0}', valeurs par defaut utilisees. Format attendu : [L/R]-[D/N]-FPS-BW (ex. R-N-45-20)"
        NotFound = "scrcpy.exe introuvable a l'emplacement {0}"
        Recording = "Enregistrement de la session en cours dans {0}"
        AlreadyRunning = "Scrcpy est deja en cours d'execution pour {0}, demarrage ignore."
        EncoderFallback = "{0} : le GPU a refuse une session d'encodage pour {1} (limite de sessions atteinte ?) - ce flux est re-encode sur le CPU ({2}) a la place."
        Launching = "Lancement de scrcpy avec les arguments : {0}"
        LaunchError = "Erreur lors du lancement de scrcpy : {0}"
        CheckHeadset = "Verification si le casque est connecte et pret pour scrcpy : {0} ({1})"
        CheckProcess = "Verification du processus scrcpy pour le casque {0} ({1})"
        ProcessFound = "Processus scrcpy trouve pour ce casque : {0}"
        RecordingChanged = "Option d'enregistrement modifiee pour {0}, redemarrage de scrcpy..."
        PipelineDead = "Pipeline de flux absent ou mort pour {0} (ffmpeg absent dans ce processus), redemarrage de scrcpy..."
        OptionsChanged = "Parametres scrcpy modifies pour {0} ({1}), redemarrage..."
        Restarting = "Redemarrage de scrcpy pour le casque {0}"
        StopTimeout = "scrcpy ne s'est pas arrete proprement pour {0} - arret force (enregistrement potentiellement incomplet)"
        StopForHeadset = "Scrcpy arrete pour le casque : {0}"
        ServerFileCopied = "Fichier serveur scrcpy copie."
        IconFileCopied = "Fichier icone scrcpy copie."
    }
    Wifi = @{
        ConfigFailed = "Echec de la configuration WiFi : {0}"
        ConnectSuccess = "WiFi connecte a '{0}' sur {1}"
        ConnectFailed = "Connexion WiFi a '{0}' echouee sur {1} : {2}"
        PasswordNotFound = "Aucun mot de passe trouve pour le SSID '{0}' dans le fichier WiFi"
        IpDetected = "IP WiFi detectee : {0}"
        ADBActivation = "== ACTIVATION WIFI ADB DEPUIS L'USB =="
        NetworksFileCorrupt   = "Fichier de reseaux WiFi corrompu ou illisible. Suppression et reinitialisation."
        NetworksSaved         = "Reseaux WiFi sauvegardes ({0} entrees)."
        NetworkAdded          = "Reseau WiFi '{0}' ajoute."
        NetworkUpdated        = "Reseau WiFi '{0}' mis a jour."
        NetworkRemoved        = "Reseau WiFi '{0}' supprime."
        NetworkNotFound       = "Reseau WiFi '{0}' introuvable."
        NetworksTitle         = "== RESEAUX WIFI CONNUS =="
        NetworksEmpty         = "Aucun reseau WiFi enregistre."
        NetworkSsidPrompt     = "Entrez le SSID (nom du reseau) : "
        NetworkPasswordPrompt = "Entrez le mot de passe : "
        NetworksManage        = " W. Gerer les reseaux WiFi connus"
        NetworkPreferred   = "Reseau WiFi '{0}' defini comme prefere."
        NetworkAlreadyPref = "Le reseau WiFi '{0}' est deja le reseau prefere."
        NetworkSetPref     = "Definir comme prefere"
        NetworkDuplicate        = "Le reseau WiFi '{0}' est deja enregistre avec un mot de passe different."
        NetworkUnchanged        = "Le reseau WiFi '{0}' est deja enregistre avec le meme mot de passe. Aucun changement."
        NetworkOverwritePrompt  = "Remplacer le mot de passe enregistre ? (O/N) : "
        PcCopyOption      = "  P. Utiliser le WiFi de cet ordinateur"
        PcDetected        = "Reseau WiFi detecte sur cet ordinateur : '{0}'"
        PcNotDetected     = "Aucune connexion WiFi active detectee sur cet ordinateur."
        PcPasswordMissing = "Impossible de lire le mot de passe de '{0}'. Veuillez le saisir manuellement."
        PcUseConfirm      = "Enregistrer ces parametres WiFi ? (O/N) : "
        NoNetworkConfigured   = "Aucun reseau WiFi configure. Ajoutez-en un via le menu Reseaux WiFi (W)."
        HeadsetOnKnownNetwork = "Le casque est deja connecte au reseau connu '{0}'."
    }
    Vqa = @{
        EnabledVQO              = "Application automatique VQO activee."
        DisabledVQO             = "Application automatique VQO desactivee."
        RecommendationApplied   = "Recommandation VQA appliquee (direction : {0})."
        Restored                = "VQA : parametres d'origine restaures."
        WarningThresholdExceeded= "CPU/GPU au-dessus du seuil de mitigation - reduction de qualite recommandee."
        HistoryReset            = "VQA : historique de session reinitialise."
        InvalidApiResponse      = "VQA : API mediamtx a retourne une reponse invalide."
    }
    Timer = @{
        Started          = "Minuterie demarree pour le casque {0} ({1}s, mode {2})"
        Stopped          = "Minuterie arretee pour le casque {0}"
        Expired          = "Minuterie expiree pour le casque {0}"
        FilesInitialized = "Fichiers minuterie initialises ({0} casques)"
        FolderCreated    = "Dossier minuterie cree : {0}"
    }

    Features = @{
        Menu      = "Fonctionnalites (activer / desactiver)"
        Title     = "FONCTIONNALITES"
        kiosks    = "Ecrans kiosques"
        talk      = "Talk (voix de l'operateur)"
        vqa       = "Automatisation de la qualite video"
        apps      = "Gestion des applications"
        On        = "active"
        Off       = "desactive"
        TurnedOn  = "{0} : active."
        TurnedOff = "{0} : desactive. Ses menus, boutons et taches de fond disparaissent, ses donnees sont conservees."
        Failed    = "Non enregistre : {0}"
        Hint      = "Touches 1 a 4 pour activer ou desactiver une fonctionnalite. Aucun redemarrage necessaire."
    }
    Shortcuts = @{
        Title        = "RACCOURCIS"
        Desktop      = "Raccourci sur le Bureau"
        Startup      = "Demarrer avec Windows (raccourci dans le dossier Demarrage)"
        On           = "present"
        Off          = "absent"
        Created      = "Raccourci cree : {0}"
        Removed      = "Raccourci supprime."
        Failed       = "Echec du raccourci : {0}"
        Hint         = "Appuyez sur 1 ou 2 pour creer ou supprimer un raccourci nomme 'VR Headset Manager v<version>'."
    }
    AdbWifi = @{
        AutoEnableNoUsb       = "Aucun casque USB detecte."
        TlsUnsupportedBrand   = "L'ADB over TLS (Debogage sans fil) n'est pas pris en charge sur les casques {0} : le firmware ne peut pas afficher la boite de confirmation. Utilisez l'ADB WiFi classique (adb tcpip)."
        AutoEnableApkMissing  = "APK ADB auto-enable introuvable : {0}"
        AutoEnableInstalling  = "Installation de l application ADB auto-enable sur {0} ..."
        AutoEnableStep        = "Application ADB auto-enable - {0} : {1}"
        AutoEnableDone        = "Application ADB auto-enable installee et configuree. Le WiFi ADB sur TLS sera reactive a chaque demarrage."
        AutoEnableUninstalled = "Application ADB auto-enable desinstallee de {0}."
        AutoEnableFailed      = "Application ADB auto-enable : une ou plusieurs etapes ont echoue - {0}"
        AutoEnableRetired     = "ADB Auto Enable est remplace par le VRHM Companion et n'est plus installe (apk.adbAutoEnableOffered dans config.json le propose a nouveau)."
        Switched              = "{0} est passe du WiFi ADB {1} au WiFi ADB {2}."
        PreferredUnavailable  = "Le WiFi ADB {2} ne peut pas etre active sur {0} ({3}) : il reste en {1} jusqu au prochain changement de mode prefere, redemarrage du casque ou de l application."
        PreferenceChanged     = "Reglages des modes WiFi ADB modifies (prefere : {0}) - verification de tous les casques et captures."
        SwitchDeferred        = "{0} est en WiFi ADB TLS pendant une capture : le passage en classique attend la fin de la capture (scrcpy.usb_switch_mode = {1})."
        ScrcpyModeSwitch      = "Le WiFi ADB de {0} est maintenant {2} - la capture quitte {1}."
        ScrcpyEndpointLost    = "Le point d'acces WiFi ADB {1} de {0} a disparu - redemarrage de la capture."
        MenuClassic           = "  1. Classique (adb tcpip, port {1})  - {0}"
        MenuTls               = "  2. ADB sur TLS (debogage sans fil)  - {0}"
        MenuPreferred         = "  3. Mode prefere  - {0} (utilise : {1})"
        MenuHint              = "  Le mode prefere est utilise des que le casque y repond ; l autre mode sert de secours."
        MenuEnabled           = "active"
        MenuDisabled          = "desactive"
        MenuSaved             = "Modes WiFi ADB enregistres. VRMonitor les applique a son prochain cycle lent."
        MenuSaveFailed        = "Modes WiFi ADB : config.json non mis a jour - {0}"
        MenuInfoSource        = "  4. Source des informations  - {0}"
        InfoSourceCompanion   = "VRHM Companion (push)"
        InfoSourceTls         = "ADB via TLS"
        InfoSourceClassic     = "ADB classique (port {0})"
        InfoSourceHint        = "  Companion = l'app du casque pousse batterie/temperature/apps ; TLS/Classique = VRHM les lit via ADB."
    }

    # Installation/provisionnement de l'appli VRHM Companion (ADR-0042 ; console ajout casque C, web).
    Companion = @{
        BootModeSynced = "Companion de {0} : mode ADB au demarrage regle sur {1} (changement global)"
        CapLabel       = "Companion"
        CapLine        = "{0} - premier plan : {1} - manettes : {2} - thermique : {3}"
        OwnerLabel     = "Proprietaire companion"
        OwnerOurs      = "ce serveur"
        OwnerForeign   = "UN AUTRE serveur VRHM {0}- touche C pour le rattacher a ce serveur"
        OwnerUnknown   = "pas encore connu"
        VersionOlder   = "Companion {0} plus ancien que la version fournie {1} - touche C pour mettre a jour"
        VersionNewer   = "Companion {0} plus recent que la version fournie {1}"
        ReattachConfirm = "Rattacher le companion de {0} a CE serveur ? L'autre serveur perdra ce casque. (O/N)"
        ReattachTokenFailed = "Impossible d'envoyer le jeton par ADB"
        ReattachIncomplete = "Jeton envoye, mais le companion n'a pas encore accepte la nouvelle adresse de rapport"
        Reattached     = "Companion sur {0} : rattache a ce serveur ({1})"
        ReattachDone   = "Le companion de {0} est maintenant rattache a ce serveur."
        ReattachFailed = "Rattachement impossible pour {0} : {1}"
        UpdateConfirm  = "Mettre a jour le companion de {0} vers la version fournie ? (O/N)"
        UpdateDone     = "Companion de {0} mis a jour."
        UpdateFailed   = "Mise a jour du companion impossible pour {0} : {1}"
        CompanionOk    = "Le companion de {0} est rattache a ce serveur et a jour."
        ApproveUnreachable    = "L'application companion ne repond pas sur ce casque."
        ApproveReadFailed     = "Le companion n'a pas renvoye sa liste d'ordinateurs de confiance."
        ApproveBadFingerprint = "Ce n'est pas une empreinte de cle (16 octets hexa, ex. 4B:B2:...)."
        ApproveNoPcKey        = "Ce PC n'a pas encore de cle adb (demarrez le serveur adb une fois)."
        ApproveChangeFailed   = "Le companion n'a pas accepte la modification ({0})."
        ApproveTitle          = "APPROBATION AUTO DU COMPANION"
        ApproveSubtitle       = "VRHM > {0} > Approbation auto du companion"
        ApproveHint           = "Le companion clique sur 'Autoriser' dans la fenetre de debogage uniquement pour les ordinateurs listes ici."
        ApproveSwitch         = "Approbation auto"
        ApproveOn             = "Active"
        ApproveOff            = "Desactive"
        ApproveThisPc         = "Cle de ce PC"
        ApproveThisPcTag      = "(ce PC)"
        ApproveTrustedHeader  = "Ordinateurs de confiance ({0})"
        ApproveNone           = "Aucun ordinateur de confiance."
        ApproveMenuToggle     = "Activer / desactiver l'approbation auto"
        ApproveMenuAddPc      = "Faire confiance a ce PC"
        ApproveMenuAdd        = "Faire confiance a un autre ordinateur (saisir l'empreinte de sa cle)"
        ApproveMenuRemove     = "Retirer un ordinateur de confiance"
        ApproveMenuClear      = "Retirer tous les ordinateurs de confiance"
        ApproveMenuReload     = "Relire"
        ApprovePromptFp       = "Empreinte de la cle (16 octets hexa, ex. 4B:B2:...)"
        ApprovePromptRemove   = "Numero de l'ordinateur a retirer"
        ApproveClearConfirm   = "Retirer tous les ordinateurs de confiance de {0} ? L'approbation auto n'approuvera alors plus aucun ordinateur. (O/N)"
        ApproveSaved          = "Enregistre."
        ApproveReading        = "Lecture du companion de {0}..."
        RefreshLine    = "{0} Hz{1}"
        RefreshForced  = " (force)"
        PowerLabel     = "Alim."
        PowerLine      = "Source d'alimentation {0} - batterie {1}"
        PowerUnplugged = "debranchee"
        PowerUnknown   = "-"
        InstallDone    = "VRHM Companion installe et provisionne."
        InstallFailed  = "Echec de l'installation de VRHM Companion : {0}"
        InstallNoUsb   = "Aucun casque USB detecte. Branchez d'abord un casque en USB."
        Installing     = "Installation de VRHM Companion sur {0}..."
        NoUsb          = "Aucun casque USB detecte"
        ApkNotFound    = "APK VRHM Companion introuvable : {0}"
        InvalidPackage = "Nom de paquet invalide : {0}"
        InstallStepFailed = "echec de l'installation : {0}"
        UninstallRefused  = "Refuse : {0} n'est pas un outil ADB gere pour casque"
        ModeForcedClassic = "ADB sur TLS non pris en charge sur cette marque : mode CLASSIC utilise"
        SkippedWifiTarget = "ignore (cible WiFi)"
        NotVerified    = "non verifie"
        StepFailed     = "echec"
        StepProvisioned = "provisionne"
        SerialUnreadable = "numero de serie illisible via adb"
        StepRequested  = "demande"
        StepKeys       = "{0} cle(s)"
        NoAdbKey       = "aucune empreinte de cle adb (lancez une fois le serveur adb)"
        Revived        = "Companion sur {0} : l'application etait arretee, relancee via ADB (demarrage du service, liste d'economie d'energie, accessibilite relie)"
        TokenHealed    = "Companion sur {0} : jeton renvoye via ADB apres des envois refuses a repetition (jeton {1}, serie {2})"
        SerialHealed   = "Companion sur {0} : numero de serie adb renvoye via ADB (l'application n'etait reconnue que par son adresse) - {1}"
        Adopt          = "Adopter"
        AdoptCancel    = "Annuler"
        TileForeign    = "Companion rattache a un autre serveur VRHM"
        InstallBusy    = "Une autre installation du Companion est en cours, reessayez dans une minute"
        AutoLabel      = "MAJ auto"
        AutoOn         = "Mise a jour auto du Companion ACTIVEE pour {0}."
        AutoOff        = "Mise a jour auto du Companion DESACTIVEE pour {0}."
        AutoInstalling = "Installation {0}..."
        AutoUpdating   = "Mise a jour {0}..."
        AutoWaiting    = "{0} en attente : {1}"
        AutoRetry      = "{0} sera retente : {1}"
        AutoFailed     = "{0} en echec : {1}"
        AutoForeign    = "rattache a un autre serveur VRHM, adoptez-le pour le mettre a jour"
        AutoRemoveAe   = "Suppression de ADB Auto Enable"
        AutoWhyOwner   = "le Companion n'indique pas a quel serveur il appartient"
        AutoWhyNoAnswer = "le Companion ne repond pas encore"
        AutoWhyVoice   = "une session vocale est en cours"
        AutoWhyBenchmark = "un benchmark est en cours"
        AutoWhyUsb     = "l'USB est occupe"
        AutoWhyOffline = "le casque est passe hors ligne"
        AutoBlocked    = "Companion sur {0} rattache a un autre serveur VRHM : non modifie"
        AutoStart      = "Companion sur {0} : {1} demarre"
        AutoDone       = "Companion sur {0} : {1} termine"
        AutoPartial    = "Companion sur {0} : certaines etapes ont echoue : {1}"
        AutoAttemptFailed = "Companion sur {0} : {1} en echec (essai {2} sur {3}) : {4}"
        TokenEpochForeign = "Companion sur {0} utilise l'epoque de jeton {1}, plus recente que ce serveur ({2}) : il appartient a une autre base VRHM. Pas de reparation automatique."
    }

    # Mise a jour de l'application (console Config > U, accordeon Mises a jour du web ; spec S12 / S13).
    Update = @{
        MenuOption          = "Mise a jour de l'application"
        Title               = "MISE A JOUR DE L'APPLICATION"
        Subtitle            = "VRHM > Config > Mise a jour de l'application"
        Installed           = "Installee : {0}, type {1}, commit {2}"
        InstalledDev        = "build de developpement"
        CommitNone          = "aucun"
        CheckNow            = "Verification de la liste des versions ..."
        CatalogOffline      = "Liste des versions indisponible : {0}"
        NoUpdate            = "Aucune version plus recente n'est disponible."
        ReleaseLine         = "  {0}  {1,-6}  {2,-10}  {3}"
        Reachable           = "accessible"
        NeedsFirst          = "necessite {0} d'abord"
        Unreachable         = "non accessible"
        Prerelease          = "pre-version"
        Major               = "MAJEURE"
        Minor               = "MINEURE"
        ChooseRelease       = "Numero de la version a installer (Entree = annuler) : "
        NoReachable         = "Aucune version ne peut etre installee depuis ici."
        Hops                = "Etapes : {0}"
        Breaking            = "Changements incompatibles : {0}"
        ConfirmApply        = "L'application redemarre apres la mise a jour. Continuer ? (O/N) : "
        Staged              = "Mise a jour vers {0} preparee. Elle s'applique au redemarrage de l'application."
        RestartHint         = "Redemarrez l'application avec 00 dans le menu principal pour l'appliquer."
        Restarting          = "L'application redemarre."
        Failed              = "Mise a jour refusee ou en echec : {0}"
        DevAvailable        = "Le mode developpement est disponible : les modifications locales peuvent etre appliquees."
        DevBlocked          = "Le mode developpement est bloque : {0}"
        DevReasonDevTree    = "ceci est un arbre de developpement"
        DevReasonOffline    = "liste des versions indisponible (hors ligne)"
        DevReasonNoCommit   = "le build installe n'a pas de commit"
        DevReasonNewerRelease = "une version plus recente existe"
        DevReasonNotUpdatable = "la version installee ne peut pas etre mise a jour"
        DevReasonOther      = "indisponible ({0})"
        DevNotAvailable     = "Le mode developpement n'est pas disponible dans cette version."
        DevCounts           = "Modifies : {0}   Ajoutes : {1}   Supprimes : {2}"
        DevWarn             = "Attention : {0}"
        DevBlockedBy        = "Bloque : {0}"
        LocalEdits          = "Modifications locales (ecrasees par la mise a jour dev) :"
        DevNoChanges        = "Aucune modification locale a appliquer."
        ZipPrompt           = "Chemin du zip de version (Entree = annuler) : "
        ZipNotFound         = "Fichier introuvable : {0}"
        ZipNoManifest       = "Ce zip ne contient pas de manifeste release.json."
        ZipInfo             = "Version du zip {0}, type {1}"
        ZipPrerelease       = "Il s'agit d'une pre-version."
        RecordingActive     = "Un enregistrement est en cours : arretez les enregistrements avant la mise a jour."
        ImportTitle         = "IMPORT D'UNE INSTALLATION PRECEDENTE"
        ImportNotAvailable  = "L'import d'une installation precedente n'est pas disponible dans cette version."
        ImportPathPrompt    = "Dossier de l'installation precedente (Entree = annuler)"
        ImportNotInstall    = "Ce dossier n'est pas une installation VR HEADSET MANAGER (ni config\config.json ni data\vrhm.db) : {0}"
        ImportItemsPrompt   = "Elements a importer, numeros separes par des virgules (Entree = tous) : "
        ImportItem_headsets = "Casques"
        ImportItem_profiles = "Profils scrcpy"
        ImportItem_crops    = "Recadrages des vues"
        ImportItem_recording = "Reglages d'enregistrement"
        ImportItem_kiosks   = "Kiosques"
        ImportItem_apps     = "Applications et favoris"
        ImportItem_wifi     = "Reseaux WiFi"
        ImportReport        = "Rapport d'import : {0}"
        ImportDone          = "Import termine."
        StateTitle          = "DERNIERE TACHE DE MISE A JOUR"
        StateNone           = "Aucune tache de mise a jour n'a ete enregistree."
        StatePhase          = "Phase : {0}"
        StateMessage        = "Message : {0}"
        PressKey            = "Appuyez sur une touche pour continuer."
        MenuCheck           = "Verifier la liste des versions"
        MenuUpdate          = "Mettre a jour vers une version"
        MenuDev             = "Mode developpement (appliquer les modifications locales)"
        MenuZip             = "Installer depuis un fichier zip"
        MenuImport          = "Importer depuis une installation precedente"
        MenuState           = "Afficher la derniere tache de mise a jour"
        MenuConfigChanges   = "Changements de configuration en attente ({0})"
        CfgTitle            = "Changements de configuration apportes par cette mise a jour :"
        CfgRetire           = "{0} n'est plus utilise et sera supprime (valeur actuelle : {1})"
        CfgRename           = "{0} est renomme en {1}, valeur conservee : {2}"
        CfgSet              = "{0} : nouvelle valeur recommandee {1} (actuelle : {2})"
        CfgSetPrompt        = "Utiliser la nouvelle valeur ? O = nouvelle valeur, N = garder l'actuelle (Entree = {0})"
        CfgChoose           = "{0} : choisir une valeur"
        CfgOption           = "    {0}. {1} {2}"
        CfgKeepOption       = "    K. Garder l'actuelle : {0}"
        CfgChoosePrompt     = "Votre choix (Entree = {0})"
        CfgReason           = "    ({0})"
        CfgNone             = "Aucun changement de configuration n'attend de decision."
        CfgApplied          = "Configuration mise a jour : {0}"
        CfgNothingChanged   = "Choix enregistres, rien a changer dans la configuration."
        CfgFailed           = "Echec du changement de configuration : {0}"
        CfgPendingTitle     = "La version installee propose des changements de configuration :"
        MenuInstalled       = "Installee : {0}"
        Cancelled           = "Annule."
        InvalidChoice       = "Choix invalide."
    }

    # Ecrans console (console_manager.ps1 + console_ui.ps1) : ecran principal "cockpit",
    # panneau casque, aide et sous-menus restyles.
    Console = @{
        Title             = "VR HEADSET MANAGER"
        Monitor           = "Moniteur"
        Web               = "Web"
        MediaMtx          = "MTX"
        Off               = "non"
        On                = "oui"
        LoadLine          = "CPU {0}%  GPU {1}%  RAM {2}%"
        LoadUnknown       = "CPU / GPU : pas encore de donnees"
        RecDrive          = "ENR {0} {1} Go libres"
        RecDriveLow       = "ENR {0} {1} Go libres - FAIBLE"
        ColId             = "ID"
        ColHeadset        = "CASQUE"
        ColLink           = "LIEN"
        ColBattery        = "BAT"
        ColCast           = "CAPTURE"
        ColAuto           = "AUTO"
        ColRec            = "ENR"
        ColProfile        = "PROFIL"
        LinkOffline       = "hors ligne"
        LinkPingOnly      = "pas d'ADB"
        LinkUnknownIp     = "pas d'IP"
        CastLive          = "EN DIRECT"
        CastIdle          = "arret"
        CastStarting      = "demarre"
        NoHeadsets        = "Aucun casque enregistre - appuyez sur H pour en ajouter un."
        DbDown            = "Base de donnees inaccessible (lecteur {0} disponible ?) - derniere liste connue, nouvel essai en cours."
        GroupHeadsets     = "CASQUES"
        GroupStreams      = "FLUX"
        GroupSite         = "SITE"
        GroupSystem       = "SYSTEME"
        TileHeadsets      = "Casques"
        TileDiscovered    = "Decouverts"
        TileApps          = "Applis"
        TileAutoCast      = "Auto-capture"
        TileProfiles      = "Profils"
        TileRecording     = "Enregistrement"
        TileKiosks        = "Kiosques"
        TileWeb           = "Moniteur web"
        TileInternet      = "Internet"
        TileServices      = "Services"
        TileConfig        = "Config"
        TileFiles         = "Fichiers/logs"
        TileQuality       = "Qualite"
        FooterQuick       = "<id> ouvrir casque   <id>x stop   <id>s demarrer   <id>r enr   <id>a auto"
        FooterSystem      = "F1/? aide   F5 recharger   0 quitter   00 redemarrer   "
        FooterShutdown    = "000 eteindre le PC"
        UnknownCommand    = "Commande inconnue '{0}' - appuyez sur F1 pour l'aide."
        UnknownHeadset    = "Aucun casque avec l'ID {0}."
        UnknownSuffix     = "Action '{1}' inconnue pour le casque {0} - utilisez x, s, r ou a."
        Reloading         = "Rechargement des modules et de la configuration..."
        PressAnyKey       = "Appuyez sur une touche pour continuer..."
        Back              = "0 / Echap  retour"
        Stopping          = "Arret de la capture de {0}..."
        CastStopped       = "Capture de {0} arretee."
        CastStopRestart   = "Capture de {0} arretee - l'auto-capture est active, elle redemarre. Tapez {1}a pour la desactiver."
        CastNotRunning    = "{0} : aucune capture en cours."
        CastStopFailed    = "{0} : la capture n'a pas pu etre arretee."
        CastStartPingKo   = "{0} ne repond pas au ping ({1}) - capture non demarree."
        AutoCastOn        = "Auto-capture ACTIVEE pour {0}."
        AutoCastOff       = "Auto-capture DESACTIVEE pour {0} - une capture en cours continue ({1}x l'arrete)."
        RecOn             = "Enregistrement ACTIVE pour {0}."
        RecOff            = "Enregistrement DESACTIVE pour {0}."
        RecLow            = "Enregistrement refuse : le disque {0} a {1} Go libres (minimum {2} Go). Modifiez scrcpy.recordFolder ou scrcpy.recordMinFreeSpaceGB."
        ActionFailed      = "Echec de l'action pour {0} - voir le log."
        WebOpened         = "Moniteur web ouvert dans le navigateur."
        PanelTitle        = "CASQUE {0}  -  {1}"
        PanelSubtitle     = "VRHM > Casques > {0}"
        PanelModel        = "Modele"
        PanelSerial       = "Serie"
        PanelAddress      = "Adresse"
        PanelLink         = "Lien"
        PanelBattery      = "Batterie"
        PanelTemp         = "Temp"
        PanelApp          = "Appli"
        PanelCast         = "Capture"
        PanelAuto         = "Auto-capture"
        PanelRec          = "Enregistrement"
        PanelProfile      = "Profil"
        PanelGroupCapture = "CAPTURE"
        PanelGroupSetup   = "REGLAGES"
        PanelGroupDevice  = "APPAREIL"
        PanelAutoCast     = "Auto-capture on/off"
        PanelStart        = "Demarrer"
        PanelKill         = "Arreter capture"
        PanelRecord       = "Enregistrement on/off"
        PanelProfileEdit  = "Profil de flux"
        PanelEyeMerge     = "Fusion des yeux"
        PanelRefreshRate  = "Frequence ecran"
        PanelSession      = "Reglages de session"
        SessionTitle      = "REGLAGES DE SESSION"
        SessionSubtitle   = "VRHM > Casque {0} > Reglages de session"
        SessionNote       = "Valables pour la session : ces reglages sont perdus au redemarrage du casque. Avec la reapplication activee, VRHM les remet seul apres chaque redemarrage."
        SessionReapply    = "Reappliquer apres redemarrage"
        SessionDoubleTap  = "Double tap lateral (passthrough)"
        SessionWideMotion = "Mode grand mouvement du suivi des mains"
        SessionGuardian   = "Pause du Guardian"
        SessionProx       = "Capteur de proximite (non = casque reste eveille)"
        SessionSharpening = "Nettete de l'image"
        SessionSharpOff   = "non"
        SessionSharpFcas  = "FidelityFX CAS"
        SessionSharpMqsr  = "Meta Quest Super Resolution"
        SessionSharpOther = "autre valeur"
        SessionDisabled   = "desactive"
        SessionEnabled    = "active"
        SessionUnknown    = "inconnu"
        SessionNoAdb      = "Connexion ADB impossible avec {0}."
        SessionDone       = "{0} : {1}"
        SessionFailed     = "Le casque n'a pas accepte le changement."
        SessionPico       = "Les reglages de session ne sont disponibles que sur les casques Meta Quest."
        KeepAwake         = "Garder le casque eveille"
        KeepAwakeNoAdb    = "Pas de reglages de session (pas de lien ADB) : seul le reglage garder eveille est disponible."
        KeepAwakeDone     = "{0} : {1} (applique via {2})"
        KeepAwakeSaved    = "Enregistre, mais non applique maintenant : {0}. Il sera applique quand le casque sera joignable."
        KeepAwakeViaCompanion = "application compagnon"
        KeepAwakeViaAdb   = "ADB"
        PanelLaunchApp    = "Lancer une appli"
        LaunchAppRunning  = "En cours : {0}  -  [K] pour la fermer"
        LaunchAppKilling  = "Fermeture de '{0}' sur {1}..."
        LaunchAppKilled   = "Application fermee."
        LaunchAppKillFail = "Echec de la fermeture de l'application."
        PanelPushWifi     = "Envoyer le WiFi"
        PanelFrame        = "Capturer une image"
        PanelSnapshot     = "Capture vers le dossier des enregistrements"
        SnapshotRunning   = "Capture de {0} en cours..."
        SnapshotDone      = "Capture de {0} enregistree : {1}"
        SnapshotFailed    = "Echec de la capture de {0} : {1}"
        PanelEdit         = "Modifier"
        PanelRemove       = "Supprimer"
        PanelDiag         = "Page DIAG"
        PanelUiReset      = "Reinitialiser l'interface du casque"
        PanelCompanion    = "Companion : rattacher / mettre a jour"
        PanelAutoUpdate   = "Companion : mise a jour auto on/off"
        PanelApprove      = "Companion : approbation auto"
        UiResetConfirm    = "Redemarrer l'interface Meta de {0} ? Le joueur retombe sur un ecran de chargement. [O/N]"
        UiResetDone       = "Interface du casque {0} redemarree."
        UiResetFailed     = "Impossible de reinitialiser l'interface de {0} : {1}"
        PanelReboot       = "Redemarrer le casque"
        RebootConfirm     = "Redemarrer {0} ? Il redemarre completement (environ une minute). [O/N]"
        RebootDone        = "Redemarrage envoye a {0}."
        RebootFailed      = "Impossible de redemarrer {0}."
        PanelFooter       = "Appuyez sur une touche - 0 / Echap retour a l'ecran principal"
        RemoveConfirm     = "Supprimer {0} du registre ? [O/N]"
        PanelWebDisabled  = "Le serveur web est desactive - la page DIAG n'est pas disponible."
        PanelGone         = "Ce casque n'est plus dans le registre."
        HelpTitle         = "RACCOURCIS CLAVIER"
        HelpMain          = "ECRAN PRINCIPAL  (taper, puis Entree)"
        HelpQuick         = "COMMANDES RAPIDES  (ID du casque d'abord, puis la lettre d'action)"
        HelpPanel         = "PANNEAU CASQUE  (une touche, sans Entree)"
        HelpSub           = "SOUS-MENUS"
        HelpSystem        = "SYSTEME  (ecran principal uniquement)"
        HelpOpen          = "Ouvrir le panneau du casque"
        HelpKill          = "Arreter sa capture en cours"
        HelpStart         = "Demarrer sa capture maintenant"
        HelpRec           = "Activer/desactiver son enregistrement"
        HelpAuto          = "Activer/desactiver son auto-capture"
        HelpHelp          = "Cette aide"
        HelpReload        = "Recharger modules et configuration"
        HelpRefresh       = "Redessiner l'ecran"
        HelpSubKeys       = "Appuyez sur la touche affichee devant une option - sans Entree."
        HelpSubBack       = "0 ou Echap revient a l'ecran precedent."
        HelpTextInput     = "Noms, adresses, ID dans les listes et valeurs se tapent et se valident avec Entree."
        HelpQuit          = "Quitter l'application"
        HelpRestart       = "Redemarrer l'application"
        HelpShutdown      = "Eteindre ce PC (demande YES, ou REBOOT pour le redemarrer)"
        HelpWeb           = "ADRESSES DU MONITEUR WEB"
        HelpWebNone       = "Le serveur web est desactive."
        HelpWebDefault    = "route par defaut"
        HelpWebNoLink     = "Les liens sont cliquables dans Windows Terminal ; dans cette fenetre console, copiez l'adresse."
        HelpLiveRefresh   ="L'en-tete et le tableau se rafraichissent toutes les {0} s tant que rien n'est tape (Console.live_refresh_sec)."
        HeadsetsTitle     = "CASQUES"
        HsScan            = "Scanner le reseau"
        HsAddManual       = "Ajouter manuellement"
        HsEdit            = "Modifier un casque"
        HsRemove          = "Supprimer un casque"
        HsLaunchApp       = "Lancer une appli"
        HsWifiAdb         = "Activer le WiFi ADB d'un casque USB"
        HsSerial          = "Enregistrer / mettre a jour par numero de serie (USB)"
        HsDiscovered      = "Appareils decouverts"
        HsCompanion       = "Installer l'appli VRHM Companion (USB, recommande)"
        HsAutoEnable      = "Installer l'appli ADB auto-enable (USB, secondaire)"
        HsDiscoveredNone  = "Aucun appareil decouvert en attente."
        ToggleHint        = "Tapez l'ID d'un casque + Entree pour basculer - Entree seule pour revenir."
        AutoCastTitle     = "AUTO-CAPTURE"
        RecordingTitle    = "ENREGISTREMENT"
        ServicesTitle     = "SERVICES"
        SvcWebRestart     = "Redemarrer le serveur web"
        SvcWebStop        = "Arreter le serveur web"
        SvcMtxRestart     = "Redemarrer MediaMTX (avec toutes les captures)"
        SvcMtxStop        = "Arreter MediaMTX"
        SvcRecast         = "URL de rediffusion video"
        SvcBenchmark      = "Benchmark des flux"
        SvcFirewall       = "Regles de blocage du pare-feu"
        SvcStatusWeb      = "Serveur web"
        SvcStatusMtx      = "MediaMTX"
        ConfigTitle       = "CONFIGURATION"
        CfgWifi           = "Reseaux WiFi"
        CfgAdbWifi        = "Modes WiFi ADB"
        CfgShortcuts      = "Raccourcis (Bureau, demarrage Windows)"
        CfgCapture        = "Mode de capture video"
        CfgQuality        = "Automatisation de la qualite video"
        CaptureStreamOnly = "flux seul"
        CaptureBoth       = "flux + fenetre locale"
        CaptureLocal      = "fenetre locale seule"
        CaptureTitle      = "MODE DE CAPTURE VIDEO"
        CaptureCurrent    = "Mode actuel"
        CaptureOpt1       = "Flux seul - pas de fenetre scrcpy, CPU minimal, flux sur le site web"
        CaptureOpt2       = "Flux + fenetre scrcpy locale"
        CaptureOpt3       = "Fenetre scrcpy locale seule - pas de flux, pas de video web"
        CaptureNote       = "Changer de mode redemarre chaque capture en cours dans le nouveau mode."
        CaptureLocalWarn  = "Seules les fenetres scrcpy locales s'ouvriront : pas de video sur les pages web ni par rediffusion."
        CaptureConfirm    = "Continuer ? [O/N]"
        CaptureSet        = "Mode de capture regle sur {0}."
        Cancelled         = "Annule."
        AdbWifiTitle      = "MODES WIFI ADB"
        FilesTitle        = "FICHIERS & LOGS"
        FilesRec          = "Ouvrir le dossier des enregistrements"
        FilesLogs         = "Ouvrir le dossier des logs"
        FilesApp          = "Ouvrir le dossier de l'application"
        FilesConfig       = "Modifier config.json"
        FilesExport       = "Exporter le registre des casques (CSV)"
        FilesLogPick      = "Ouvrir un fichier de log"
        FilesBundle       = "Creer un zip des logs pour le support (2 derniers jours)"
        QualityTitle      = "AUTOMATISATION DE LA QUALITE VIDEO"
        BenchmarkTitle    = "BENCHMARK DES FLUX"
    }

    # Voice: push to talk groups, headset listen and PC microphone talk (voice manager + console CLI).
    Voice = @{
        Disabled            = 'Talk est desactive dans la configuration.'
        GroupNameInvalid    = 'Le nom du groupe doit contenir de 1 a 40 caracteres.'
        GroupColorInvalid   = 'La couleur du groupe doit ressembler a #3b82f6.'
        GroupExists         = 'Un groupe avec ce nom existe deja.'
        GroupUnknown        = 'Groupe inconnu.'
        OpNameEmpty         = 'Un nom est requis.'
        OpNameTooLong       = 'Un nom a {0} caracteres au plus.'
        OpNameBadChar       = 'Un nom ne peut pas contenir < > & " \ ni de caractere de controle.'
        OpNameExists        = 'Ce nom est deja dans la liste.'
        OpNameUnknown       = 'Ce nom n''est pas dans la liste.'
        OpNameLast          = 'Gardez au moins un nom.'
        TargetAll           = 'Tous les casques'
        NoTarget            = 'Aucun casque avec une adresse connue dans cette cible.'
        NoConnected         = 'Aucun casque connecte dans cette cible.'
        NoHeadsetReached    = 'Aucun casque n''a repondu.'
        CompanionNoVoice    = 'Le VRHM Companion de ce casque ne gere pas la voix : reinstallez le Companion depuis la page des parametres du casque.'
        IssueMissing        = 'Pas de parole : l''application VRHM Companion n''est pas installee. Installez-la depuis la page des parametres du casque.'
        IssueForeign        = 'Pas de parole : l''application VRHM Companion est rattachee a un autre serveur VRHM. Adoptez le casque depuis sa page de parametres.'
        IssueSilent         = 'Pas de parole : l''application VRHM Companion ne repond pas. Ouvrez-la dans le casque, ou reinstallez-la depuis la page des parametres du casque.'
        IssueOld            = 'VRHM Companion {0} est trop ancien, il faut la version {1}. Mettez-le a jour depuis la page des parametres du casque.'
        CliStateIssues      = 'Casques en ligne pas prets pour la parole :'
        DeliveryTitle       = 'Qui vous entend'
        DeliveryHeard       = 'vous entend'
        DeliverySilent      = 'recoit du silence'
        DeliveryWaiting     = 'attend le son'
        DeliveryError       = 'ne recoit rien'
        DeliveryIdle        = 'ne joue pas'
        DeliveryNoVoice     = 'Companion sans voix'
        DeliveryUnreachable = 'pas de reponse'
        DeliveryReduced     = '(pres de vous, {0} dB)'
        DeliverySummary     = '{0}/{1} casques vous entendent'
        FfmpegMissing       = 'ffmpeg.exe est introuvable.'
        SoundUnknown        = 'Son inconnu.'
        SoundTooBig         = 'Le fichier doit faire entre 64 octets et 3 Mo.'
        SoundFormat         = 'Ce n''est pas un fichier audio (MP3, WAV, OGG, FLAC ou M4A).'
        Sound_station       = 'Carillon de gare'
        Sound_twotone       = 'Deux tons'
        Sound_bell          = 'Cloche douce'
        Sound_beep          = 'Bip radio'
        Sound_rise          = 'Montant (debut de conference)'
        Sound_horn          = 'Corne (annonce)'
        Sound_roger         = 'Bip de fin (fin d annonce)'
        Sound_fall          = 'Descendant (fin de conference)'
        ScrcpyMissing       = 'scrcpy.exe est introuvable.'
        NeedMediaMtx        = 'Le streaming (MediaMTX) est desactive : activez-le dans la configuration pour utiliser Talk.'
        NeedStreamMode      = 'Le mode de capture est LocalWindow, qui n''a pas de serveur de streaming : passez a un mode streaming.'
        MediaMtxDown        = 'Le serveur de streaming (MediaMTX) ne repond pas.'
        DeviceInvalid       = 'Nom de peripherique audio invalide.'
        HeadsetUnknown      = 'Casque inconnu.'
        HeadsetNotReachable = 'Le casque n''est pas joignable en USB ou en ADB WiFi.'
        ListenNoAudio       = 'Aucun son n''est venu du microphone du casque (voir le log scrcpy de {0}).'
        ListenPushFailed    = 'ffmpeg s''est arrete juste apres son demarrage (voir {0}).'
        CliTile             = 'Parler'
        CliTitle            = 'VOIX / TALK'
        CliList             = 'Lister les groupes'
        CliCreate           = 'Creer un groupe'
        CliRename           = 'Renommer ou changer la couleur d''un groupe'
        CliDelete           = 'Supprimer un groupe'
        CliMembers          = 'Definir les membres d''un groupe'
        CliListen           = 'Ecouter un casque, un groupe ou tous (on/off)'
        CliTestTone         = 'Envoyer un ton de test'
        CliPcMic            = 'Parler depuis le micro de ce PC'
        CliState            = 'Afficher l''etat'
        CliHttps            = 'Acces tablette et telephone (HTTPS)'
        CliHttpsOff         = 'La page Parler en HTTPS est desactivee (PTT.https_enabled dans la configuration).'
        CliHttpsDown        = 'La page Parler en HTTPS ne tourne pas sur le port {0}. Redemarrez l''application et acceptez la demande du pare-feu ; la raison est dans le journal.'
        CliHttpsOn          = 'La page Parler en HTTPS tourne sur le port {0}. Sur la tablette, ouvrez :'
        CliHttpsFingerprint = 'Empreinte du certificat (SHA-256), a comparer sur la tablette :'
        HttpsListening      = 'Le site web est aussi servi en HTTPS sur le port {0}.'
        HttpsFailed         = 'Le site web ne peut pas etre servi en HTTPS sur le port {0} : {1}'
        HttpsFirewallPending = 'la regle du pare-feu Windows n''est pas encore creee. Redemarrez l''application et acceptez la demande administrateur.'
        HttpsNewCa          = 'Parler en HTTPS : nouvelle autorite de certification locale creee. Les tablettes qui faisaient confiance a la precedente doivent recommencer.'
        CliEnabled          = 'Talk pour toute l''application : {0} (couper arrete toutes les communications)'
        CliStopAll          = 'Tout arreter'
        CliStatus           = '{0} groupe(s), {1} session(s) de parole, {2} ecoute(s)'
        CliNoGroups         = 'Aucun groupe voix pour le moment.'
        CliPromptName       = 'Nom du groupe'
        CliPromptColor      = 'Couleur #rrggbb (vide = par defaut)'
        CliPromptGroupId    = 'Id du groupe'
        CliPromptHeadsetIds = 'Ids des casques separes par des virgules (vide = personne)'
        CliPromptHeadsetId  = 'Id du casque'
        CliPromptTarget     = 'Cible : id du casque, g<id du groupe> ou A pour tous les casques'
        CliPromptSeconds    = 'Duree en secondes (defaut {0})'
        CliPromptDevice     = 'Numero du microphone'
        CliBadInput         = 'Saisie invalide.'
        CliCreated          = 'Groupe cree.'
        CliSaved            = 'Enregistre.'
        CliMovedFrom        = '{0} deplace depuis {1} (un casque est dans une seule equipe).'
        CliDeleted          = 'Groupe supprime.'
        CliConfirmDelete    = 'Supprimer le groupe ''{0}'' ? (O/N)'
        CliListenStarting   = 'Demarrage de la capture du microphone (environ 5 secondes)...'
        CliListenOn         = 'Ecoute du casque {0} sur {1}.'
        CliListenOff        = 'Ecoute du casque {0} arretee.'
        CliToneSending      = 'Envoi du ton de test...'
        CliNoDevices        = 'Aucun peripherique de capture audio trouve (ffmpeg est-il installe ?).'
        CliTalking          = 'Vous parlez. Appuyez sur une touche pour arreter.'
        CliTalkEnded        = 'Fin de la parole.'
        CliStateTalks       = 'Sessions de parole :'
        CliStateListens     = 'Ecoutes :'
        CliStatePushes      = 'Audio operateur sur ce PC :'
        CliStopped          = 'Tout est arrete.'
        CliStoppedPartial   = 'Arrete, mais certains casques n''ont pas repondu.'
        ListenAlreadyStarting = 'L''ecoute de ce casque est deja en cours de demarrage.'
        EmergencyStopped    = 'Arrete par un arret d''urgence.'
        ListenBridgeFailed  = 'Le relais audio n''a pas pu demarrer.'
        RemoteOperatorRequired = 'Un nom d''operateur est requis.'
        CallGone            = 'Cet appel etait deja termine.'
        TalkStopped         = 'La prise de parole a ete arretee pendant son demarrage.'
        PttOffHeadset       = 'Talk est coupe sur ce casque.'
        PttOffTarget        = 'Talk est coupe sur tous les casques de cette cible.'
        CliOperators        = 'Operateurs : tout le monde ou un groupe'
        CliNoOperators      = "Aucun operateur : ouvrez d'abord la page Talk."
        CliScopeGlobal      = 'tout le monde'
        CliPromptOperator   = "Numero de l'operateur"
        CliPromptScope      = 'Id du groupe, ou 0 pour tout le monde'
        OperatorUnknown     = 'Operateur inconnu.'
        NotAllowed          = 'Votre profil ne permet pas cette action.'
        OutOfScope          = "{0} est limite au groupe '{1}'."
        CliPttSwitch        = 'Activer ou couper Talk sur un casque'
        CliMicSource        = 'Source du micro des casques : {0}'
        CliMicSourceSet     = 'Source du micro des casques : {0}. Effet a la prochaine ecoute.'
        CliNear             = 'Baisser la voix dans un casque proche de l''operateur : {0}'
        CliReadyMics        = 'Micros des joueurs gardes prets (app casque 1.8+) : {0}'
        CliAnnounceWait     = 'Annonce : attendre la fin du son avant la voix : {0}'
        CliLevels           = 'Niveaux de voix des casques : haut-parleur {0} %, micro {1} %'
        CliLevelsAll        = 'Tous les casques'
        CliLevelsWho        = 'Id du casque, G + id de l''equipe (G2), ou 0 pour tous les casques'
        CliLevelsWhat       = 'S = haut-parleur (0-100), M = micro (0-200), R = comme tous les casques'
        CliLevelsValue      = 'Niveau en %'
        CliSounds           = 'Sons : annonce, debut et fin de conference'
        CliSoundsTitle      = 'SONS DE LA VOIX'
        CliNames            = 'Noms d''operateur au hasard (de)'
        CliNamesTitle       = 'NOMS D''OPERATEUR AU HASARD'
        CliNamesCount       = '{0} noms{1}'
        CliNamesBuiltIn     = 'liste d''origine'
        CliNamesList        = 'Lister les noms'
        CliNamesAdd         = 'Ajouter un nom'
        CliNamesRemove      = 'Retirer un nom'
        CliNamesReset       = 'Remettre les noms d''origine'
        CliNamesResetConfirm = 'Remettre les {0} noms d''origine ? Les noms ajoutes sont retires. (O/N)'
        CliPromptOpName     = 'Nom'
        CliSoundNone        = 'Aucun son'
        CliSoundChime       = 'Carillon du casque'
        CliNoSounds         = 'Aucun son ajoute pour l''instant.'
        CliPromptNumber     = 'Numero'
        CliSoundAnnounce    = 'Son d''annonce : {0}'
        CliSoundAnnounceEnd = 'Son de fin d annonce : {0}'
        CliSoundConfStart   = 'Son de debut de conference : {0}'
        CliSoundConfStop    = 'Son de fin de conference : {0}'
        CliSoundAdd         = 'Ajouter un son depuis un fichier (MP3, WAV, OGG, FLAC, M4A)'
        CliSoundDelete      = 'Supprimer un son ajoute'
        CliSoundPlay        = 'Jouer un son dans des casques'
        CliPromptSoundFile  = 'Chemin complet du fichier audio'
        CliPromptSoundName  = 'Nom (vide = nom du fichier)'
        CliSoundAdded       = 'Son ajoute : {0}'
        CliSoundPlayed      = 'Lecture ({0} s).'
        ListenInConference  = 'Ce casque est dans une conference : vous l''y entendez.'
        CliAnnounce         = 'Annonce depuis le microphone de ce PC (vous seul etes entendu)'
        CliConference       = 'Conference d''un groupe ou de tout le monde (on/off)'
        CliConferenceSet    = 'Conference : {0}'
        CliAnswerTail       = 'Talkie-walkie : les joueurs restent entendus {0} s apres le relachement (0 = seulement pendant l''appui)'
        CliPromptTail       = 'Secondes (0 a 60)'
        CliMaxSpeakers      = 'Voix simultanees dans une conference : {0}'
        CliPromptMaxSpeakers = 'Nombre de voix (1 a 8)'
        CliPttSwitchLater   = 'enregistre, le casque le recevra quand il repondra ({0})'
        Talk = @{
            OnAirSwitch         = 'A l''antenne'
            OnAirTip            = 'Couper pour quitter votre appel et arreter votre parole et vos ecoutes sur cette page (les autres operateurs continuent)'
            OffAirDone          = 'Hors antenne : votre appel, votre parole et vos ecoutes sur cette page sont arretes.'
            PartOff             = 'Hors antenne : remettez A l''antenne pour parler.'
            MySettings          = 'Mes reglages'
            SettingsClose       = 'Fermer'
            TabCall             = 'Appel'
            TabGroups           = 'Groupes'
            TeamsTitle          = 'Equipes'
            AllTeam             = 'Tous les casques'
            HeadsetsConnected   = 'Casques (connectes seulement)'
            NoHeadsetOnline     = 'Aucun casque de cette equipe n''est connecte.'
            NConnected          = '{0} connecte(s)'
            ConfNone            = 'Aucune conference en cours'
            ConfRunning         = 'Conference en cours'
            InCall              = 'En appel {0}'
            ConfOnText          = 'Conference active : les joueurs s''entendent'
            Join                = 'Rejoindre'
            Leave               = 'Quitter'
            JoinHint            = 'Rejoignez pour parler et annoncer'
            AnnounceTo          = "a {0}`n{1} connecte(s)"
            MuteMe              = 'Couper mon micro'
            UnmuteMe            = 'Rouvrir mon micro'
            HotkeyHint          = 'touche : {0}'
            MuteHeadset         = 'Couper ce casque pour moi'
            UnmuteHeadset       = 'Reentendre ce casque'
            MuteHeadsetConf     = 'En conference : couper un casque demande une mise a jour du Companion'
            HeadsetMutedTag     = 'coupe'
            InCallTag           = 'en appel'
            CallHeadset         = 'Appeler {0} seul'
            HangUpHeadset       = 'Raccrocher {0}'
            HoldHeadset         = 'Maintenir pour parler a {0}'
            AnnouncingTitle     = '{0} fait une annonce'
            AnnouncingSub       = 'a {0} - {1}'
            AnnounceOverlayBody = 'Tout le reste est coupe jusqu''a la fin de l''annonce. STOP ALL reste disponible dans les reglages.'
            MyLevels            = 'Mes niveaux'
            MyVoiceLevel        = 'Ma voix dans les casques'
            HearLevel           = 'J''entends les joueurs a'
            SoundProcessing     = 'Traitement du son'
            EchoRemover         = 'Anti-echo'
            AutoGain            = 'Gain automatique (joueurs)'
            HotkeyLabel         = 'Touche pour parler'
            SetKey              = 'Choisir'
            SetKeyWait          = 'Appuyez sur une touche...'
            AdminSettings       = 'Reglages Talk du serveur (admin)'
            EmergencyStop       = 'Arret d''urgence total'
            StopConfirmTitle    = 'Arreter toutes les communications ?'
            StopConfirmBody     = 'Tous les appels, conferences, annonces et ecoutes s''arretent, pour tous les operateurs.'
            StopConfirmCheck    = 'J''ai compris'
            Cancel              = 'Annuler'
            StopAllBtn          = 'Tout arreter'
            TeamLevels          = 'Niveaux de l''equipe'
            TeamMenu            = 'Menu de l''equipe'
            ChangeColor         = 'Changer la couleur'
            CustomColor         = 'Couleur perso'
            ColorHue            = 'Teinte'
            ColorLight          = 'Clarte'
            ColorSet            = 'Valider'
            RenameTeam          = 'Renommer'
            NoOperator          = 'aucun operateur'
            LevelSpeakerShort   = 'Haut-parleur'
            LevelMicShort       = 'Micro'
            PttSettings         = 'Reglages PTT'
            ListenInConference  = 'En conference : vous y entendez ce casque.'
            Conference          = 'Conference'
            ConferenceTip       = 'Tout le monde ici s''entend, mains libres. Le micro d''un casque n''est envoye que pendant que son joueur parle.'
            ConferenceStarting  = 'Demarrage...'
            ConferenceIn        = '{0} casque(s) sur {1}'
            ConferenceEmpty     = 'Aucun casque ici.'
            ConferenceNoOnline  = 'Active - en attente d''un casque en ligne.'
            ConferenceTalking   = 'Parle : {0}'
            ConferenceWaiting   = 'En attente : la conference globale est active.'
            ConferencePaused    = 'En pause pendant une annonce'
            ConferenceHear      = 'Ecouter'
            ConferenceHearing   = 'En ecoute'
            ConferenceOffline   = 'ne repond pas'
            ConferenceOld       = 'application VRHM trop ancienne (1.8.0 requise)'
            ConferenceOffState  = 'Talk desactive'
            ConferenceJoining   = 'connexion en cours'
            ConferenceError     = 'micro coupe sur le casque'
            Announce            = 'ANNONCE'
            AnnounceHorn        = 'Carillon...'
            AnnounceOn          = 'ANNONCE EN COURS'
            AnnounceTip         = 'Vous seul etes entendu : les conferences et les autres operateurs sont muets jusqu''a la fin.'
            AnnounceBanner      = 'ANNONCE - {0} vers {1}. Les conferences et les autres operateurs sont muets.'
            OperatorDice        = 'Un autre nom au hasard'
            PttOff              = 'Coupe'
            PttOffTitle         = 'Talk est coupe sur ce casque. Ouvrez son menu pour l''activer.'
            PttOffGroup         = 'Talk est coupe sur tous les casques de ce groupe.'
            PttSwitch           = 'Talk sur ce casque'
            PttSwitchLater      = 'Enregistre. Le casque le recevra quand il repondra.'
            TrustRetry          = 'Reessayer'
            TrustNoServer       = 'Le serveur VRHM ne repond pas.'
            TrustTitle          = 'Utiliser cet appareil comme talkie-walkie'
            TrustIntro          = 'La page Talk ne fonctionne qu''en HTTPS sur cet appareil : les navigateurs n''autorisent le micro que la.'
            TrustChecking       = 'Verification de cet appareil...'
            TrustReady          = 'Cet appareil est pret. Ouverture de la page Parler...'
            TrustQuickBody      = 'Le navigateur affiche un avertissement car le certificat vient de votre propre PC VRHM, pas d''une societe publique. Choisissez Parametres avances, puis Continuer. Il peut redemander apres quelques jours.'
            TrustQuickButton    = 'Recharger en HTTPS'
            TrustCaTitle        = 'Ne plus voir l''avertissement sur cet appareil'
            TrustCaBody         = 'Plus aucun avertissement sur cet appareil, meme si le PC VRHM change d''adresse.'
            TrustCaButton       = 'Telecharger le certificat'
            TrustAndroid        = 'Android'
            TrustAndroid1       = 'Touchez Telecharger le certificat.'
            TrustAndroid2       = 'Ouvrez les Parametres et cherchez "Certificat CA" (Securite, Chiffrement et identifiants, Installer un certificat).'
            TrustAndroid3       = 'Choisissez Certificat CA, Installer quand meme, puis VRHM-Talk-CA.crt.'
            TrustAndroid4       = 'Revenez sur cette page : la page Parler s''ouvre toute seule.'
            TrustIos            = 'iPad et iPhone (Safari)'
            TrustIos1           = 'Touchez Telecharger le certificat et autorisez le profil.'
            TrustIos2           = 'Reglages, General, VPN et gestion de l''appareil : installez le profil VRHM Talk CA.'
            TrustIos3           = 'Reglages, General, Informations, Reglages des certificats : activez VRHM Talk CA.'
            TrustIos4           = 'Revenez sur cette page : la page Parler s''ouvre toute seule.'
            TrustFingerprint    = 'Empreinte du certificat (SHA-256). Elle doit etre identique a celle affichee sur le PC VRHM, menu console Voix, touche H :'
            TrustLimits         = 'Ce certificat ne peut garantir que des adresses de reseau prive, jamais des sites web publics.'
            TrustOff            = 'La page Parler securisee ne tourne pas sur le PC VRHM. Redemarrez VRHM sur ce PC et acceptez la demande du pare-feu, puis rechargez cette page.'
            PageTitle           = 'Talk'
            NoMicTitle          = 'Le microphone n''est pas disponible dans ce navigateur.'
            NoMicBody           = 'Les navigateurs n''autorisent le microphone que sur une page HTTPS ou sur localhost, et cette page a ete ouverte en HTTP simple. Vous pouvez quand meme controler les groupes, ecouter les joueurs et utiliser les boutons, mais aucune voix n''est envoyee.'
            DisabledTitle       = 'Talk est desactive.'
            DisabledBody        = 'Activez-le dans la configuration de l''application (section Talk).'
            NoMediaMtxTitle     = 'Serveur de streaming indisponible.'
            NoMediaMtxBody      = 'MediaMTX est desactive dans la configuration : la voix ne peut donc etre ni envoyee ni recue.'
            OperatorLabel       = 'Nom de l''operateur'
            OperatorPath        = 'Chemin vocal'
            OperatorPlaceholder = 'Votre nom'
            OperatorInvalid     = 'Saisissez un nom (lettres ou chiffres).'
            OperatorNoLetters   = 'Ce nom ne contient aucune lettre ou chiffre utilisable : le chemin vocal sera "operator".'
            MicLabel            = 'Microphone'
            MicTest             = 'Maintenir pour tester'
            MicOff              = 'Microphone coupe (s''ouvre quand vous parlez)'
            MicConnecting       = 'Connexion...'
            MicLive             = 'Microphone ouvert'
            MicReady            = 'Pret sur {0} casque(s) - rien n''est envoye avant l''appui'
            MicRetry            = 'Nouvel essai de connexion ({0})...'
            MicError            = 'Erreur de microphone'
            MicDenied           = 'L''acces au microphone a ete refuse. Autorisez-le dans la barre d''adresse du navigateur et reessayez.'
            MicNotFound         = 'Aucun microphone n''a ete trouve sur cet appareil.'
            MicFailed           = 'Le microphone n''a pas pu demarrer : {0}'
            MicEnded            = 'Le microphone a ete deconnecte.'
            NeedName            = 'Saisissez d''abord votre nom d''operateur.'
            OptionsLabel        = 'Options'
            CallModeLabel       = 'Mode d''appel'
            ModeWalkie          = 'Talkie-walkie'
            ModeWalkieHint      = 'Maintenir pour parler'
            ModePhone           = 'Appel telephonique'
            ModePhoneHint       = 'Cliquer pour ouvrir, dans les deux sens'
            HalfDuplexLabel     = 'Couper l''ecoute pendant qu''un operateur parle (utile seulement si vous entendez encore un echo)'
            LoopWarn            = 'Boucle audio : votre micro entend le casque. Votre voix est baissee pour arreter le sifflement. Eloignez le micro du casque.'
            ListenLoop          = 'Boucle audio entre vos haut-parleurs et le casque : l''ecoute est baissee. Baissez les haut-parleurs ou mettez des ecouteurs.'
            OperatorInUse       = 'Un autre appareil utilise le nom {0} en ce moment.'
            StopAll             = 'TOUT ARRETER'
            StopAllDone         = 'Tout est arrete.'
            StopAllPartial      = 'Arrete, mais certains casques n''ont pas repondu.'
            StatusNobody        = 'Personne ne parle.'
            StatusTalking       = '{0} parle a {1}'
            StatusYouTalking    = 'Vous parlez a {0}'
            StatusListening     = 'Ecoute : {0}'
            StatusServerDown    = 'Serveur injoignable'
            TargetAll           = 'Tous les casques'
            PttAll              = 'Parler a TOUS les casques'
            ListenAll           = 'Ecouter TOUS les casques'
            ListenGroup         = 'Ecouter {0}'
            ListenTargetOn      = "Arreter l'ecoute ({0})"
            ListenNobody        = 'Aucun casque a ecouter : {0}'
            ListenSkipped       = 'Pas ecoute : {0}'
            ListenSkipOff       = 'Talk coupe'
            ListenSkipOffline   = 'hors ligne'
            OperatorsTitle      = 'Operateurs'
            OperatorDrag        = 'Glisser vers la section globale ou vers un groupe (ou touches Gauche / Droite)'
            OperatorsNone       = 'Aucun operateur ici : glissez-en un.'
            GlobalTitle         = 'Global'
            ScopeEveryone       = 'Tout le monde'
            ScopeYou            = 'vous'
            ScopeChanged        = 'Vous parlez a et entendez maintenant : {0}'
            PttAllOn            = 'EN COURS vers TOUS les casques'
            PttGroup            = 'Parler a {0}'
            PttGroupOn          = 'EN COURS vers {0}'
            PttHeadset          = 'Parler'
            PttHearing          = 'Ecoute'
            PttHearingTip       = 'Vous entendez le joueur. L''ecoute s''arrete seule quelques secondes apres le dernier mot. Appuyez pour reparler.'
            PttNoAnswer         = 'Vous ne pouvez pas entendre ce joueur : {0}'
            PttToggleHide       = 'Masquer les boutons parler'
            PttToggleShow       = 'Afficher les boutons parler'
            PttButtonHold       = 'Maintenir pour parler a ce casque'
            PttButtonCall       = 'Appeler ce casque : vous vous entendez jusqu''a ce que vous raccrochiez'
            PttButtonHangUp     = 'Terminer l''appel'
            PttCall             = 'Appeler'
            PttCallTo           = 'Appeler {0}'
            PttCallAll          = 'Appeler TOUS les casques'
            PttCalling          = 'Appel...'
            PttHangUp           = 'Raccrocher'
            CallEnded           = 'L''appel a ete termine.'
            JoinCall            = 'Rejoindre l''appel'
            InCallWith          = 'En appel : {0}'
            InCallWithTip       = 'Ce casque est dans votre appel avec {0}. Appuyer pour quitter cet appel.'
            LeaveCall           = 'Quitter l''appel'
            JoinCallTip         = 'Parler a ce casque seulement et l''entendre tout de suite.'
            JoinGroup           = 'Rejoindre {0}'
            LeaveGroup          = 'Quitter {0}'
            JoinAll             = 'Rejoindre tout le monde'
            LeaveAll            = 'Quitter tout le monde'
            JoinConference      = 'Rejoindre la conference'
            LeaveConference     = 'Quitter la conference'
            JoinPlace           = 'Rejoindre {0}'
            LeavePlace          = 'Quitter {0}'
            JoinTip             = 'Entendre les joueurs tout de suite. Appel : votre micro est ouvert sauf en sourdine. Talkie-walkie : maintenir pour parler.'
            Mute                = 'Couper le micro'
            Muted               = 'Micro coupe'
            MuteTip             = 'Micro coupe : vous ecoutez seulement. Touchez encore pour parler.'
            LevelsTitle         = 'Niveaux de voix des casques'
            LevelSpeaker        = 'Haut-parleur casque'
            LevelMic            = 'Micro casque'
            LevelSpeakerTip     = 'Volume de votre voix dans les casques : jamais plus bas que cette part du volume du casque, meme quand le joueur a baisse le son.'
            LevelMicTip         = 'Volume auquel vous entendez les joueurs (100 % = tel que recu).'
            LevelsCustom        = 'Personnaliser par casque'
            LevelsCustomOn      = 'Masquer les niveaux par casque'
            LevelReset          = 'Comme les autres'
            LevelResetTip       = 'Ce casque suit de nouveau les niveaux globaux.'
            LevelOwn            = 'Niveaux propres'
            LevelFailed         = 'Le niveau n''a pas ete enregistre : {0}'
            HoldToTalk          = 'Maintenir pour parler'
            HoldTalking         = 'Vous parlez...'
            HoldToTalkTip       = 'Votre micro est ouvert tant que vous maintenez. Vous entendez toujours les joueurs.'
            ConfStart           = 'Demarrer la conference'
            ConfStop            = 'Arreter la conference'
            ConferenceOffText   = 'Conference arretee'
            JoinedNoConference  = 'les joueurs ne s''entendent pas entre eux'
            JoinedYou           = 'Vous y etes'
            ConfStoppedLeft     = 'La conference a ete arretee : vous l''avez quittee.'
            ScopeBanner         = 'Vous etes dans {0} : seuls les casques de {0} sont affiches.'
            ScopeBackGlobal     = 'Revenir en Global'
            ShowOfflineLabel    = 'Afficher les casques hors ligne'
            HeadsetOfflineTitle = 'Hors ligne : le casque n''est pas connecte'
            AnnounceSound       = 'Son d''annonce... parlez apres'
            PttHeadsetOn        = 'EN COURS'
            PttEmptyGroup       = 'Ce groupe ne contient aucun casque.'
            GroupsTitle         = 'Equipes'
            NewGroup            = '+ Equipe'
            NewGroupName        = 'Equipe {0}'
            PoolTitle           = 'Non affectes'
            PoolEmpty           = 'Tous les casques sont dans un groupe.'
            BlockEmpty          = 'Deposez des casques ici.'
            NoHeadsets          = 'Aucun casque n''est encore enregistre.'
            Rename              = 'Cliquez pour renommer'
            Recolor             = 'Couleur du groupe'
            DeleteGroup         = 'Supprimer l''equipe'
            ConfirmDelete       = 'Supprimer l''equipe "{0}" ? Les casques restent enregistres.'
            GripTitle           = 'Glissez pour deplacer vers une autre equipe (un casque est dans une seule equipe). Deposez sur Non affectes pour le sortir de son equipe.'
            TileMenu            = 'Groupes de ce casque'
            TileMenuTitle       = 'Equipe'
            Listen              = 'Ecouter'
            ListenStarting      = 'Demarrage...'
            ListenOn            = 'Ecoute en cours'
            ListenRemote        = 'Ecouter ici'
            ListenTap           = 'Touchez pour lire'
            ListenFailed        = 'Impossible d''ecouter {0} : {1}'
            ListenLost          = 'Le son de {0} s''est arrete.'
            MicPathApp          = 'Son envoye par l''application VRHM du casque'
            MicPathScrcpy       = 'Son capture par scrcpy (delai plus long)'
            TalkFailed          = 'Echec de l''envoi de la voix : {0}'
            TalkPartial         = 'Non joint : {0}'
            MicDeviceLabel      = 'Micro utilise'
            MicDeviceDefault    = 'Micro par defaut'
            MicLevel            = 'Niveau du micro'
            OnAir               = 'A L''ANTENNE'
            MicSilentWarn       = 'Aucun son de votre micro : verifiez qu''il n''est pas coupe et que le bon micro est choisi.'
            HeardYes            = 'Vous entend'
            HeardSilent         = 'Recoit du silence'
            HeardWaiting        = 'Attend le son'
            HeardNo             = 'Ne recoit rien'
            HeardNoVoice        = 'Companion trop ancien'
            HeardSummary        = '{0}/{1} casques vous entendent'
            HeardReduced        = 'Pres de vous : {0} dB'
            HeardReducedTip     = 'Ce casque est pres de vous. Il joue votre voix moins fort pour eviter une boucle sonore.'
            ListenNear          = 'Pres de vous : bas'
            ListenNearTap       = 'Appuyez une fois pour le volume normal, encore une fois pour arreter.'
            ListenNearTip       = 'Ce casque entend les haut-parleurs du PC : il est a cote de vous. Son ecoute est baissee ici pour ne pas tout entendre deux fois.'
            Disabled            = 'Talk est desactive dans la configuration.'
            ServerError         = 'Erreur du serveur.'
            Saved               = 'Enregistre.'
            ErrGeneric          = 'La requete a echoue.'
            Help                = 'Choisissez une equipe puis Rejoindre pour entendre ses joueurs. Mode appel : votre micro reste ouvert tant que vous etes dedans ; Couper mon micro pour seulement ecouter. Mode talkie-walkie : maintenez Maintenir pour parler (ou la touche {0}). Lancer la conference permet aux joueurs de l''equipe de s''entendre. Annonce (une fois dedans) : les joueurs n''entendent que vous. Dans Groupes, glissez un casque ou un operateur vers une autre equipe (un casque est dans une seule equipe) ; deposez un casque sur Non affectes pour le sortir de son equipe.'
            OnlineYes           = 'en ligne'
            OnlineNo            = 'hors ligne'
            RemoteReleased = 'Prise de parole a distance coupee automatiquement (aucun relachement de touche recu).'
            RemoteDuplicate = 'Une autre page Talk utilise ce nom d''operateur. Seule la plus ancienne repond au Stream Deck : une page par nom d''operateur.'
        }
    }
    Firewall = @{
        BannerTitle         = 'Le pare-feu Windows bloque VR Headset Manager ({0} regle(s))'
        BannerWhy           = 'Une regle Bloquer du pare-feu l''emporte sur toute regle Autoriser : les casques ne peuvent plus joindre ce PC (Talk, restreaming, ADB en WiFi). Windows la cree quand on clique sur Annuler dans sa fenetre du pare-feu.'
        ImpactMediaMtx      = 'Les casques n''atteignent plus MediaMTX : Talk et restreaming en panne.'
        ImpactAdb           = 'ADB en WiFi ne peut plus se connecter aux casques.'
        ImpactTools         = 'Les outils de capture video ne recoivent plus rien des casques.'
        ImpactHost          = 'L''hote PowerShell est bloque : le serveur web et la decouverte companion sont injoignables.'
        ImpactInstall       = 'Un programme de cette installation ne peut plus recevoir de connexions.'
        ImpactPortWeb       = 'L''interface web ne peut pas etre ouverte depuis les autres appareils.'
        ImpactPortTalk      = 'Les tablettes et telephones ne peuvent pas ouvrir la page Parler en HTTPS : pas de microphone pour parler.'
        ImpactPortMediaMtx  = 'Les casques n''atteignent plus MediaMTX : Talk et restreaming en panne.'
        ImpactPortCompanion = 'Les reponses de decouverte companion sont bloquees.'
        FixCommandIntro     = 'Ouvrez PowerShell en administrateur et lancez :'
        NeedsAdmin          = 'Ce processus ne tourne pas en administrateur : il ne peut pas supprimer les regles lui-meme.'
        FixButton           = 'Supprimer ces regles'
        FixConfirm          = 'Supprimer {0} regle(s) de blocage du pare-feu ? Seules les regles listees ici sont supprimees.'
        CopyButton          = 'Copier la commande'
        Copied              = 'Copie'
        Removed             = '{0} regle(s) supprimee(s).'
        NothingToRemove     = 'Aucune regle de blocage a supprimer.'
        RemoveFailed        = 'Certaines regles n''ont pas pu etre supprimees.'
        InfoManual          = 'Regle de blocage sur {0}, posee par un administrateur - a verifier a la main (VRHM ne la supprime pas).'
        PortDataIncomplete  = 'Certaines regles de port n''ont pas pu etre lues sans droits administrateur : cette liste peut etre incomplete.'
        TaskTitle           = 'SUPPRIMER LES REGLES DE BLOCAGE'
        TaskDetails         = 'Suppression de ces regles entrantes Bloquer (elles l''emportent sur toute regle Autoriser) :'
        TaskAction          = 'Supprimer les regles'
        CliTitle            = 'REGLES DE BLOCAGE DU PARE-FEU'
        CliNone             = 'Aucune regle de blocage du pare-feu pour cette installation.'
        CliIntro            = 'Ces regles Bloquer l''emportent sur les regles Autoriser de VR Headset Manager :'
        CliOthers           = 'Autres programmes ressemblant a VRHM aussi bloques (autres copies, non supprimes ici) : {0}'
        CliRemoveKey        = 'Supprimer ces regles'
        CliConfirmRemove    = 'Supprimer {0} regle(s) de blocage ? Une fenetre administrateur peut s''ouvrir. (O/N)'
        CliRemoved          = '{0} regle(s) supprimee(s).'
        CliRemoveFailed     = 'Certaines regles sont toujours presentes. En administrateur, lancez : {0}'
        CliDeclined         = 'Rien n''a ete supprime (refuse ou annule).'
        CliCheckFailed      = 'Le pare-feu n''a pas pu etre lu : {0}'
        CliCockpit          = 'PARE-FEU bloque {0} regle(s) : {1} - menu Services, touche F'
    }
    Power = @{
        Tile                 = 'Alimentation (tout)'
        Title                = 'ALIMENTATION - TOUS LES APPAREILS'
        Counts               = 'Casques : {0}   Ecrans kiosque : {1}'
        RestartHeadsets      = 'Redemarrer tous les casques'
        ShutdownHeadsets     = 'Eteindre tous les casques'
        RestartKiosks        = 'Redemarrer tous les ecrans kiosque'
        ShutdownKiosks       = 'Eteindre tous les ecrans kiosque'
        RestartDevices       = 'Redemarrer tous les casques et ecrans kiosque'
        ShutdownDevices      = 'Eteindre tous les casques et ecrans kiosque'
        ShutdownEverything   = 'Tout eteindre : casques, kiosques, cette application et ce PC'
        Confirm              = '{0} ? (O/N)'
        ConfirmEverything    = 'Tapez YES pour eteindre tous les casques, tous les ecrans kiosque, l''application et ce PC'
        CountsNoKiosk             = 'Casques : {0}'
        ShutdownEverythingNoKiosk = 'Tout eteindre : casques, cette application et ce PC'
        ConfirmEverythingNoKiosk  = "Tapez YES pour eteindre tous les casques, l'application et ce PC"
        ResultOk             = 'ordre envoye'
        ResultFailed         = 'ECHEC : {0}'
        NothingToDo          = 'Aucun appareil enregistre pour cet ordre.'
        HostRestartScheduled = 'Redemarrage de l''ordinateur hote programme dans {0}s'
    }
}
