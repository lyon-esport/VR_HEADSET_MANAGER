@{
    # ==========================================
    # adb_*.ps1 (adb_transport, adb_telemetry, adb_apps, adb_device_settings)
    # ==========================================
    FeatureNotImplemented = "This feature is not yet implemented"
    NoHeadsetToAdd = "No headset detected to add!"
    ADBServerNotRunning = "ADB server not running. Starting server..."
    ADBServerStarted = "ADB server started successfully"
    ADBServerAlreadyRunning = "ADB server is already running (PID: {0})"
    FailedStartADBServer = "Failed to start ADB server: {0}"
    ADBServerStopped = "ADB server stopped"
    ADBServerStopFailed = "Failed to stop ADB server: {0}"
    ADBNotFound = "ADB not found at {0}"
    ApkNotFound = "APK not found: {0}"
    NoHeadsetDetected = "No headset detected"
    HeadsetDetected = "Headset detected: {0} [ {1} ]"
    ApkAlreadyInstalled = "APK {0} is already installed (version {1})"
    Reinstalling = "Reinstalling"
    InstallingApk = "Installing APK..."
    ApkInstallFailed = "APK installation failed"
    ConfiguringPermissions = "Configuring permissions..."
    ActivatingWifiAdbMode = "Activating WiFi ADB mode..."
    ErrorOccurred = "ERROR: {0}"
    UsbDebugNotAuthorized = "USB ADB debug not authorized: please accept USB debugging on the headset"
    UserCancelled = "Cancellation requested by user"
    NoUsbHeadsetOrDaemonIssue = "No USB headset detected or issue with ADB daemon"
    DeveloperModeHint = "--> Is the headset in developer mode?"
    MaxAttemptsReached = "Maximum number of attempts reached ({0})"
    ADBExecutableNotFound = "ADB executable not found at {0}"
    SearchingUsbHeadset = "Searching for USB-connected headset..."
    NoUsbAdbDevice = "No USB ADB device detected"
    BackToMainMenu = ">> Back to main menu..."
    CurrentlyConnectedSsid = "Currently connected to SSID: {0}"
    HeadsetNotConnectedToSsid = "Headset is not connected to SSID {0}."
    SwitchToSsidPrompt = "Switch headset to SSID {0} (defined in config)? [Y/N]"
    KeepingCurrentWifi = "Keeping current WiFi. Enabling ADB over WiFi only."
    UsbAdbDeviceDetected = "USB ADB device detected."
    ADBExecutionFailed = "ADB execution failed: {0}"
    ActivatingWifiNetwork = "Activating WIFI network {0} on headset {1} [{2}]"
    RetrievingIp = "Retrieving IP address..."
    UnableRetrieveIp = "Unable to retrieve IP. Check the headset WiFi connection."
    ActivatingWifiAdbPort = "Activating WiFi ADB on port {0}..."
    CheckingPortOpen = "Checking port {0}..."
    PortOpened = "Port {0} opened successfully on {1}"
    IpAlreadyKnown = "Headset IP already present in known headsets list"
    PortOpenFailed = "Failed to open port {0}"
    ADBError = "ERROR: {0}"
    UsbInstallPrompt = "OPTIONAL: Do you want to install OculusWirelessAdb? (Y/n)"
    AddToKnownPrompt = "Do you want to add it to known headsets? (Y/N)"
    HeadsetNamePrompt = "What name do you want to give it?"
    AddingHeadsetToList = "Adding headset to the list"
    ReturnToMainMenu = ">> Returning to main menu"
    NoUsbHeadsetDetectedPrompt = "No USB headset detected. Connect it via USB and press ENTER (Q to quit)."
    RetryPrompt = "Retry? [Enter to retry ({0}/{1}); 0 to quit]"
    UserCancelledUsbDetection = "User cancelled USB detection."
    NoUsbAdbDeviceFound = "No USB ADB device found after {0} attempts."
    UsbHeadsetConnected = "USB headset connected: '{0}' ({1})"
    UsbWifiAdbEnabled = "WiFi ADB enabled for '{0}' at {1}:{2}"
    UsbHeadsetNoWifiIp = "USB headset '{0}' has no WiFi IP - skipping wireless ADB."
    UsbHeadsetIpUpdated = "IP updated for '{0}': {1} -> {2}"
    QueryControllerStatus = "Querying controller status via OVRRemoteService for {0}"
    ControllerStatusFailed = "Failed to retrieve controller status via OVRRemoteService: {0}"
    DumpsysUnknownCommand = "'dumpsys' returned 'unknown command' - developer mode may not be enabled on the headset"
    ControllerBatteryStatus = "Headset {0} Controller {1} : Battery={2}% Status={3} Tracking={4}"
    BatteryStatusQuery = "Querying battery status for device {0}"
    NoBatteryData = "No battery data returned by adb for {0}"
    BatteryStatus = "Battery status for {0} : Level={1}% Charging={2} Temp={3}C MaxCharging={4}W"
    DisconnectingAll = "All ADB devices are now disconnected"
    NoActiveAdbConnection = "No active ADB connection for {0}, attempting to connect..."
    DisconnectFailed = "Failed to disconnect ADB devices: {0}"
    HeadsetRebooting = "Rebooting headset {0}..."
    HeadsetShuttingDown = "Shutting down headset {0}..."
    HeadsetRecentering = "Triggering view recenter on headset {0}..."
    AdbWifiAlreadyConnected = "ADB WiFi already connected to {0}"
    AdbWifiConnecting = "Connecting to headset {0} via ADB WiFi..."
    AdbWifiPingFailed = "Headset {0} is not reachable on the network (ping failed)"
    AdbWifiPortClosed = "ADB port {0} is not open on {1} - WiFi ADB is not active"
    AdbWifiDevModeHint = "--> Check that developer mode is enabled and WiFi ADB is activated on the headset"
    AdbWifiConnected = "Connected to {0} via ADB WiFi"
    AdbWifiConnectFailed = "ADB WiFi connection failed to {0}: {1}"
    AdbCmdDeviceNull = "Invoke-AdbCommand: Device parameter is null"
    AdbCmdPingFailed = "Device {0} is not reachable (ping failed)"
    AdbCmdPortClosed = "ADB port {1} is closed on {0} - verify developer mode is enabled"
    AdbCmdWifiNotConnected = "ADB WiFi not connected to {0} after connect attempt"
    AdbCmdUsbNotDetected = "No USB ADB device detected"
    AdbCmdUsbUnauthorized = "USB debugging not authorized on {0} - accept the prompt on the headset"
    AdbCmdFailed = "ADB command failed on {0} (exit {2}): '{1}' -> {3}"
    AppNotFound         = "App '{0}' is not installed on {1}"
    AppNotThirdParty    = "App '{0}' is a system app and cannot be uninstalled on {1}"
    AppUninstalling     = "Uninstalling '{0}' from {1}..."
    AppUninstallSuccess = "App '{0}' successfully uninstalled from {1}"
    AppUninstallFailed  = "Failed to uninstall '{0}' from {1}: {2}"
    ApkFileNotFound     = "No .apk file found in: {0}"
    ApkInstallSuccess   = "App '{0}' installed successfully on {1}"
    ObbFolderFound      = "OBB data folder found for '{0}', uploading to headset..."
    ObbPushSuccess      = "OBB data for '{0}' pushed successfully to {1}"
    ObbPushFailed       = "Failed to push OBB data for '{0}' to {1}: {2}"
    AppUpdateChecking    = "Checking pending app updates on {0}..."
    AppUpdateFound       = "Found {0} pending app update(s) on {1}"
    AppUpdateNoPending   = "No pending app updates on {0}"
    AppUpdateStarting    = "Starting update for '{0}' on {1}..."
    AppUpdateSuccess     = "Update started successfully for '{0}' on {1}"
    AppUpdateFailed      = "Failed to start update for '{0}' on {1}"
    AppUpdateNotFound    = "No staged update found for '{0}' on {1}"

    # ==========================================
    # console_manager.ps1
    # ==========================================
    # Main Menu
    EnableWifiADB = " +. Enable Wifi ADB on a connected headset "
    MenuWebServerDisabled = "Web server is disabled in config.json. Enable it under Configuration to use this option."
    ServicesRunning = "RUNNING (PID {0})"
    ServicesStopped = "STOPPED"
    ServicesWebServerRestarted = "Web server restarted."
    ServicesWebServerStopped   = "Web server stopped."
    ServicesMediaMtxRestarted  = "MediaMtx restart requested: the monitor restarts it with the running captures."
    ServicesMediaMtxStopped    = "MediaMtx stop requested."
    EnterChoice = "Enter your choice"
    PressEnterToContinue = "Press Enter to continue"
    PingKO = "PING {0} KO -> Return to previous menu in 5s."
    
    VideoRecastTitle = "== VIDEO RECAST - RTSP / WebRTC =="
    VideoRecastHeader = "Copy a stream URL to clipboard"
    VideoRecastProtocol = "Protocol : {0}  |  [P] Change protocol"
    VideoRecastURLLine = " {0}. {1,-20}  {2}"
    VideoRecastCopied = "  Copied to clipboard: {0}"
    VideoRecastInvalidChoice = "  Invalid choice. Press any key to return."
    InternetOK = "Network internet connection operational"
    InternetProblem = " Internet connection problem "
    Goodbye = "Goodbye ! Closing the application and related processes..."
    Restarting = "Restarting the application - closing current instance and relaunching..."
    HostShutdownConfirm = "WARNING: this will power off the physical computer running VR HEADSET MANAGER. It will need to be turned back on manually."
    HostShutdownConfirmPrompt = "Type YES to shut this PC down, REBOOT to restart it"
    HostShutdownScheduled = "Host computer shutdown scheduled in {0}s"
    # SubMenu Stream
    SelectHeadsetToStream = "=== [1] SELECT HEADSET TO STREAM ==="
    AddHeadsetFirst = " Add a headset first ! "
    YourChoiceCancel = " Your choice (0 to cancel) >>"
    ReturnPrevious = "Return to previous menu."
    InvalidID = "Invalid ID '{0}' or unrecognized option. Please enter a valid ID, or '0' to cancel."
    # SubMenu Add
    ReturnPreviousMenu = "`t 0. Return to previous menu"
    YourChoice = " Your choice >>"
    NetworkScanLaunch = "Launching network scan for headset addition."
    ManualAdd = "Manual addition of a headset."
    ManualModify = "Manual modification of a headset."
    RemoveHeadset = "== REMOVE A HEADSET =="
    InvalidOption = "Invalid option. Please enter 1, 2, 3 or 0."
    # SubMenu Edit
    ModifyHeadsetManually = "=== [3] MODIFY A HEADSET MANUALLY ==="
    NoHeadsetToModify = "No headset to modify."
    EnterIDToModify = "Enter the ID of the headset to modify (or 0 to return to menu)"
    ReturnFromEdit = "Return to previous menu from editing."
    InvalidIDRetry = "Invalid ID. Please try again."
    ModifiableFields = "Modifiable fields :"
    FieldName = "1. Name"
    FieldIPAddress = "2. IPAddress"
    FieldScrcpyAutoRestart = "3. scrcpy_AutoRestart"
    FieldRecording = "4. Recording"
    FieldScrcpyProfile = "5. ScrcpyProfile ([L/R]-[D/N]-FPS-BW, e.g. R-N-45-20)"
    EnterFieldNumber = "Enter the number of the field to modify (1-5)"
    InvalidFieldNumber = "Invalid field number. Please try again."
    CurrentValue = "Current value of '{0}' : {1}"
    EnterNewValueBool = "Enter the new value for '{0}' (True/False)"
    InvalidBoolValue = "Invalid value. Please enter True or False."
    InvalidScrcpyProfileFormat = "Invalid profile format. Expected [L/R]-[D/N]-FPS-BW (e.g. R-N-45-20)"
    EnterNewValue = "New value for the field '{0}'"
    # SubMenu Remove
    NoHeadsetFound = "No headset found in the file. No deletion possible."
    NoHeadsetToDelete = "There is no headset to delete."
    RemoveHeadsetTitle = "=== [3] REMOVE A HEADSET ==="
    EnterIDToDelete = "`t [1-{0}] : Enter the ID of the headset to delete "
    DeleteAll = "`t ALL : Delete ALL headsets"
    ReturnPreviousOption = "`t 0   : Return to previous menu"
    ConfirmDeleteAll = "Are you sure you want to delete all headsets ? (y/n)"
    AllDeleted = "All headsets have been deleted from the file."
    AllDeletedMsg = "All headsets have been deleted"
    DeletionCancelled = "Deletion cancelled."
    InvalidIDOrOption = "Invalid ID or unrecognized option. Please enter a valid ID, 'ALL' or '0'."
    # SubMenu Manage
    ManageHeadset = "=== [4] HEADSET MANAGEMENT ==="
    InstallOculusApp = "`t 1. Install Oculus Wifi ADB app on a headset (USB + developer mode required)"
    EnableWifiADBOnly = "`t 2. Enable Wifi ADB on a headset only (USB + developer mode required)"
    InstallApp = "`t 3. Install an application (Not available)"
    LaunchApp = "`t 4. Launch an application in the headset(Not available)"
    KillApp = "`t 5. Kill an application in the headset (Not available)"
    UninstallApp = "`t 6. Uninstall an application in the headset (Not available)"
    InstallOculusTitle = "== INSTALL OCULUS WIFI ADB APP (USB CONNECTION REQUIRED) =="
    StartWifiADB = "== START WIFI ADB (USB CONNECTION REQUIRED) =="
    AppManager = "== APPLICATION MANAGER =="
    NotDeveloped = "This feature is not yet developed"
    UnrecognizedOption = "Unrecognized option. Please enter a valid ID, or '0'."
    ReturnMainMenu = "Return to main menu"
    # SubMenu ScrcpyTracking
    NoHeadsetInFile = "No headset found in the known headsets file."
    Separator = "------------------------------------------"
    Return = "0. Return"
    Choice = "Choice"
    # SubMenu Scrcpy options 
    # SubMenu Recording
    IDNameScrcpyProfile = "[ID] `t NAME             `t Eye | Audio | FPS | Bitrate"
    # SubMenu FilesAndFolders
    OpenRecordings = "Opening recordings folder."
    OpenLogs = "Opening logs folder."
    OpenApp = "Opening application folder."
    OpenConfig = "Opening configuration file."
    OpenKnownHeadsets = "Opening known headsets configuration file."
    # Log picker (console equivalent of the log-type dropdown on help.html).
    # Nested on purpose: Import-PowerShellDataFile caps a hashtable literal at 500
    # top-level pairs and this file is already near it.
    Logs = @{
        OpenLogFile = "`t 6. Open a specific log file"
        SelectType  = "Select a log type:"
        SelectFile  = "Select a log file:"
        NoFiles     = "No log files found in '{0}'."
        Opening     = "Opening log file: {0}"
        Cancel      = "`t 0. Cancel"
        BundleBuilding = "Building the support zip of the logs..."
        BundleDone     = "Support zip created: {0} ({1} files, {2} MB). Send this file for analysis."
        BundleFailed   = "Support zip failed: {0}"
        BundleProgress = "  {0}% - {1} / {2} MB read, {3} / {4} files, zip {5} MB"
    }
    # Open-File
    FileNotExist = "The file '{0}' does not exist."

    # ==========================================
    # config_files_loader.ps1
    # ==========================================
    CsvFileNotFound = "Headset CSV file does not exist at path: {0}"
    CsvFileEmpty = "CSV file empty or does not match requirements."
    CsvHeadersMismatch = "CSV file headers do not match requirements. Missing or extra headers detected."
    CsvNoDataRows = "CSV file exists with correct headers but contains no data rows."
    CsvValidationPassed = "CSV file validation passed: correct headers and contains data."
    CsvValidationError = "Error validating headset CSV file: {0}"

    # ==========================================
    # scripts_init.ps1
    # ==========================================
    TranslationsLoaded = "Translations loaded for language: {0}"
    LogRetentionPurged = "Deleted {0} old log file(s) older than {1} days."
    WebServerAlreadyRunning = "Web server already running on port {0} (PID {1})"
    WebServerStale = "Web server PID {0} is no longer serving on port {1} - relaunching"
    WebServerLinkLine    = "  http://{0}:{1}/ {2}"
    WebServerStarted = "Web server started on port {0} (PID {1})"
    WebServerStopped = "Web server stopped (PID {0})"
    MdnsResponderStarted   = "mDNS responder started - you can now browse to http://{0}.local:{1}"
    MdnsResponderStopped   = "mDNS responder stopped"
    MdnsResponderError     = "mDNS responder failed to bind port 5353: {0}"
    MdnsFirewallRuleExists = "mDNS firewall rule already current (UDP 5353)"
    WebServerConfigReadFailed     = "[WebServer] Could not read config.json, using default port {0}"
    WebServerDisabled             = "[WebServer] Web server is disabled in config.json. Exiting."
    WebServerWebsiteFolderNotFound = "[WebServer] ERROR: website folder not found at: {0}"
    WebServerStartingOnPort       = "[WebServer] Starting on port {0}..."
    WebServerServingFrom          = "[WebServer] Serving files from: {0}"
    WebServerNoLanAddress         = "[WebServer] WARNING: No RFC 1918 LAN address found. Server listening on all interfaces."
    WebServerListenerFailed       = "[WebServer] ERROR: Failed to start listener on port {0}"
    WebServerUrlAclHint           = "[WebServer] Ensure the URL ACL is registered (run the app once as admin, or see computer_setup.ps1)"
    WebServerListenerError        = "[WebServer] {0}"
    WebServerListening            = "[WebServer] Listening on http://+:{0}/ - press Ctrl+C to stop"
    NetworkProfileCurrent = "Current network profile: {0}"
    NetworkProfileFailed = "Failed to retrieve network profile: {0}"
    FirewallRuleCreating = "Creating firewall rule for ADB.exe"
    FirewallRuleExists = "Firewall rule already exists and is correctly configured"
    FirewallRuleFailed = "Failed to manage firewall rule: {0}"
    FirewallConfigSkipped = "Firewall configuration for ADB failed or skipped"
    FirewallSetupIncomplete = "One or more approved setup tasks could not be confirmed afterward ({0}). Windows may still block these features - re-run the app as administrator, or apply the rule(s) manually."
    AwakeModeActivated = "Awake mode activated: screen lock and sleep are disabled."
    AwakeModeDeactivated = "Awake mode deactivated: normal sleep/lock behaviour restored."
    DefenderExclusionSkipped    = "Windows Defender exclusion: real-time protection not active or folder already excluded"
    DefenderExclusionPending    = "Windows Defender exclusion: scheduling setup task for {0}"
    CriticalBinariesMissingTitle = "CRITICAL: required program files are missing - the application cannot start"
    CriticalBinariesMissingHint  = "Check that the 'sources' folder is complete and that config.json paths are correct, then restart."
    PressEnterToExit             = "Press Enter to exit"

    # ==========================================
    # headsets_manager.ps1
    # ==========================================
    HeadsetCsvPathEmpty = "The CSV headset file path is empty or not defined."
    HeadsetCsvNotFound = "The specified CSV file does not exist: {0}"
    HeadsetCsvReadError = "Error reading the CSV file."
    NoHeadsetToDisplay = "No known headset to display!"
    InvalidFieldsIgnored = "The following fields are invalid and will be ignored: {0}"
    NoHeadsetFoundInFile = "No headset found to display in {0}."
    NoHeadsetInInfosFile = "No VR headset found in file {0}."
    HeadsetIpExists = "A headset with IP {0} already exists in the list!"
    HeadsetSerialExists = "A headset with serial number {0} already exists in the list ('{1}')."

    # ==========================================
    # Embedded database (SQLite)
    # NOTE: nested under one top-level key on purpose, same reason as Discovery
    # and Kiosk below. Use $msg.Database.* (resolve with Get-MessageString when
    # the key arrives as a dotted string).
    # ==========================================
    Database = @{
        AssemblyNotFound   = "Database engine not found: System.Data.SQLite.dll is missing at '{0}'."
        InteropNotFound    = "Database engine not found: SQLite.Interop.dll is missing at '{0}'. It must sit in the x64 subfolder next to System.Data.SQLite.dll."
        InitFailed         = "The database could not be opened or created: {0}"
        IntegrityFailed    = "Database integrity check failed: {0}"
        RestoredFromBackup = "Database restored from backup '{0}'."
        NoBackupAvailable  = "The database is damaged and no usable backup was found. Starting from an empty database."
        SchemaMigrated     = "Database schema updated to version {0}."
        SchemaMismatch     = "Database schema version mismatch: the file is at {0} but this version expects {1}. Restart the application."
        Ready              = "Database ready (role {0}, schema version {1})."
    }

    # ==========================================
    # Headset registry messages
    # NOTE: nested under one top-level key on purpose, same reason as Database
    # above - the top-level table is at its 500-pair limit. Use $msg.Headset.*
    # ==========================================
    Headset = @{
        NameExists    = "A headset named '{0}' already exists (ID {1}). Names identify a headset in the apps, favourites and timer features, so they must be unique."
        ExportedTo    = "Headset registry exported to {0}"
        ScrcpyOptSetDefaultView = "Set default view for this model (used for new headsets)"
        NameAmbiguous = "More than one headset is named '{0}'. Using ID {1}. Rename one of them: apps and favourites are resolved by name and will be attached to the wrong headset."
        # --- WiFi push (console + POST /api/headsets/push-wifi) ---
        WifiMenuEntry     = "7. Push a WiFi network to a headset"
        WifiPickHeadset   = "Headset ID (0 to go back)"
        WifiPickNetwork   = "WiFi network number (0 to go back)"
        WifiNoNetworks    = "No WiFi network is registered on this server (Configuration -> WiFi networks)."
        WifiScanning      = "Asking the headset which networks it can see..."
        WifiNotVisible    = "The headset cannot see '{0}' - nothing was pushed, it stays on its current network."
        WifiVisibleKnown  = "Networks this headset can see and this server knows: {0}"
        WifiPushOk        = "Headset '{0}' was moved to WiFi network '{1}'."
        WifiPushFailed    = "WiFi push failed: {0}"
        WifiPreferredTag  = "(preferred)"
        # --- VRMonitor state line of the main menu header (Get-VRMonitorStatusText) ---
        MonitorRunning    = "Headset monitoring: running"
        MonitorRestarted  = "Headset monitoring: running - restarted automatically {0} time(s), last at {1}"
        MonitorDown       = "Headset monitoring: STOPPED - automatic restart in progress"
        MonitorGaveUp     = "Headset monitoring: STOPPED - too many restarts, restart the application (00)"
        # --- Full-frame capture for designing a scrcpy view (console + POST /api/headset-screen-frame) ---
        FrameMenuEntry    = "8. Capture a full-screen frame (to design a capture view)"
        FramePickHeadset  = "Headset ID (0 to go back)"
        FrameCapturing    = "Capturing one full frame of '{0}' with scrcpy (a few seconds)..."
        FrameSaved        = "Frame saved: {0} ({1} x {2} px, over {3}). Crop values (w:h:x:y) are in these pixels."
        FrameFailed       = "Frame capture failed: {0}"

        # --- Forced display refresh rate (console + POST /api/headset-settings/apply) ---
        RefreshMenuEntry   = "9. Force the display refresh rate of a headset (Meta Quest)"
        RefreshPickHeadset = "Headset ID (0 to go back)"
        RefreshCurrent     = "Current forced refresh rate of {0}: {1}"
        RefreshPickRate    = "Choose a refresh rate (number, 0 to go back)"
        RefreshApplied     = "Refresh rate of {0} forced to {1} Hz (until the next reboot)."
        RefreshFailed      = "Could not set the refresh rate: {0}"
    }

    # ==========================================
    # Serial-keyed identity + background network discovery
    # NOTE: nested under one top-level key on purpose, same reason as Kiosk below -
    # Import-PowerShellDataFile enforces a hard 500 key/value-pair limit on a single
    # hashtable literal and the top-level table is at that limit. Use $msg.Discovery.*
    # ==========================================
    Binaries = @{
        MissingTitle   = "Missing program file: {0}"
        MissingPath    = "Expected at: {0}"
        OptDownload    = "[1] Download it from the internet: the version of this release, or the latest one (default)"
        OptPath        = "[2] Select the path of an existing copy"
        OptStop        = "[3] Stop the application"
        Choice         = "Your choice (Enter = 1)"
        Downloading    = "Downloading {0} - please wait..."
        DownloadOk     = "{0} {1} installed in {2}"
        DownloadFailed = "Download failed: {0}"
        AskPath        = "Folder (or exe) of an existing {0} copy"
        PathInvalid    = "Not usable: {0} not found in that location."
        CopyFailed     = "Could not copy the folder: {0}"
        Copied         = "Copied to {0}"
        NoDownload     = "No download source exists for {0}."
        Stopping       = "Application stopped at the operator's request."
        NonInteractive = "Missing program file(s) and no console to ask: exiting."
        StillMissing   = "Program file(s) still missing after recovery: exiting."
        FfprobeMissing = "ffprobe.exe not found next to ffmpeg ({0}). Optional; it comes with the ffmpeg download."
    }
    Discovery = @{
        # --- Set-HeadsetIdentity ---
        IdentityMoved         = "Headset '{0}' moved: {1} -> {2} (source: {3})"
        IdentityReleased      = "Headset '{0}' released address {1}: it is now used by serial {2} (source: {3}). Address set to unknown."
        IdentityAdopted       = "Headset '{0}' adopted serial {1} at {2} (source: {3})"
        IdentityUnknownSerial = "Unknown serial {0} seen at {1} (source: {2}) - not added."
        UnknownIpPoolEmpty    = "No free placeholder address left in 127.0.0.2-254; reusing 127.0.0.254."
        IpUnknownLabel        = "IP unknown"
        IpInvalid             = "Invalid IP address: {0}"
        # --- Background network discovery ---
        SweepStart            = "Headset discovery: scanning {0}..."
        SweepDone             = "Headset discovery: {0} device(s) found in {1}s."
        SweepModes            = "Headset discovery: classic={0}, TLS={1} (mDNS services: {2}), sweep took {3} ms."
        SweepFailed           = "Headset discovery sweep failed: {0}"
        Found                 = "Headset discovery: {0} ({1}) at {2}"
        UnknownDevice         = "Headset discovery: unknown device {0} ({1}) at {2} - waiting for operator."
        Forgotten             = "Headset discovery: serial {0} will never be proposed again."
        Disabled              = "Headset discovery is disabled."
        NoPending             = "No discovered device pending."
        # --- Console sub-menu ---
        MenuTitle             = "=== DISCOVERED DEVICES ==="
        MenuActions           = "[number] select a device  |  [R] Refresh  |  [0] Back"
        MenuDeviceActions     = "[A] Add to the list  |  [F] Forget permanently  |  [0] Back"
        PromptName            = "Name for this headset (letters, digits, spaces, hyphens)"
        AddedOk               = "Headset '{0}' added."
        AddFailed             = "Failed to add headset: {0}"
        ForgetConfirm         = "Forget device {0} permanently? It will never be proposed again. [Y/N]"
    }
    HeadsetAdding = "Adding a new headset: {0} ({1})"
    HeadsetFieldUpdated = "Field '{0}' updated for ID {1} with value '{2}'"
    HeadsetFieldNotExist = "Error: Field '{0}' does not exist in the list."
    HeadsetIdNotFound = "Error: No headset found with ID {0}."
    HeadsetRemoved = "Headset with ID {0} {1} has been removed."
    HeadsetsSaved = "Headsets have been reassigned IDs and saved to '{0}'."

    # ==========================================
    # headsets_monitoring.ps1
    # ==========================================
    JobNotFound = "Job {0} not found -- Don't need to kill it"
    JobCannotBeStopped = "Job {0} cannot be stopped"
    JobStopped = "Job {0} [ID {1}] stopped"
    JobStarting = "Starting Job {0} (cycle {1})"
    DebugConfigFilePath = "ConfigFilePath: {0}"
    DebugKnownHeadsetsPath = "knownHeadsetsFilePath: {0}"
    DebugKnownHeadsetsInfosPath = "knownHeadsetsInfosFilePath: {0}"
    CheckingHeadsets = "Check for {0} headsets"
    UpdatingSerialNumber = "Updating SerialNumber for {0} ({1}) to {2}"
    InstalledAppsCacheUpdated = "Installed apps cache updated for {0} ({1} apps)"
    InstalledAppsCacheFailed  = "Failed to update installed apps cache for {0}: {1}"
    UpdatingModel = "Updating Model for {0} ({1}) to {2}"
    JobInfoCollected = "JOB - Detailed info collected for {0} headsets"
    JobRestartsIn = "JOB {0} - Restarts in {1} sec"
    BatteryPowerState    = "Battery power state for {0}: {1}"
    BatteryTimeEstimate  = "Battery time estimate for {0}: {1} min ({2})"
    AdbInfoFailed = "Failed to get ADB info for {0}: {1}"
    AppDisplayNameResolved = "MetaMetadata: resolved '{0}' -> '{1}'"
    AppDisplayNameNotFound = "MetaMetadata: no entry for '{0}', cached as-is"

    # ==========================================
    # network_scanner.ps1
    # ==========================================
    ScanConnecting = "Connecting to {0}..."
    ScanConnected = "Connected to {0} -- Model: {1}, Serial number: {2}"
    ScanConnectionFailed = "Connection failed to {0} -- Skipping."
    ScanAddingHeadset = "Adding headset: {0} ({1}) - Model: {2}, S/N: {3}"
    ScanStarting = "Scanning {0} IP addresses on port {1}"
    NetworkWaitTitle = "No valid network IP address detected on any network interface."
    NetworkWaitBypassHint = "Waiting for a valid IP address (DHCP)... Press any key to skip this check."
    NetworkWaitWaiting = "Waiting for valid network IP"
    NetworkWaitFound = "Valid network IP address detected: {0} ({1})"
    NetworkWaitBypassed = "Network wait bypassed by user - continuing startup without a confirmed network IP."

    # ==========================================
    # scrcpy_launcher.ps1
    # ==========================================
    AdbPortNotResponding = "ADB port {0} is not responding => Connect the headset via USB first and/or launch the Oculus Wifi ADB application"

    # ==========================================
    # console_manager.ps1 (additional)
    # ==========================================
    InvalidIDModification = "Invalid ID entered for modification: {0}"
    InvalidOptionAdd = "Invalid option entered in the add menu."
    InvalidFieldNumberEntered = "Invalid field number entered: {0}"
    # SubMenu LaunchApp
    LaunchAppTitle = "=== LAUNCH APP ON HEADSET ==="
    LaunchAppSelectHeadset = "Step 1 - Select a headset:"
    LaunchAppSelectApp = "Step 2 - Select an app to launch (or [F<n>] to toggle favorite, [0] to return):"
    LaunchAppFavorites = "--- FAVORITES ---"
    LaunchAppAllApps = "--- ALL APPS ---"
    LaunchAppLaunching = "Launching '{0}' on {1}..."
    LaunchAppSuccess = "App launched successfully."
    LaunchAppFailed = "Failed to launch app."
    LaunchAppFavAdded = "'{0}' added to favorites."
    LaunchAppFavRemoved = "'{0}' removed from favorites."
    LaunchAppFavAlready = "'{0}' is already in favorites."
    LaunchAppNoHeadsets = "No known headsets found. Add a headset first."
    LaunchAppLoadingApps = "Loading installed apps from {0}..."
    LaunchAppNoApps = "No apps found on headset."
    LaunchAppInvalidChoice = "Invalid choice: {0}"
    InvalidBoolValueField = "Invalid value for boolean field '{0}': {1}"
    FolderNotExist = "Folder path does not exist or is not a directory: {0}"

    # ==========================================
    # restream.ps1
    # ==========================================
    MediaMtxNotEnabled = "Restream is disabled in config (mediamtx.enabled = false)"
    MediaMtxNotFound = "mediamtx.exe not found at: {0}"
    MediaMtxAlreadyRunning = "MediaMtx is already running (PID: {0})"
    MediaMtxStarting = "Starting mediamtx restream server..."
    MediaMtxStarted = "MediaMtx started successfully (PID: {0})"
    MediaMtxStartFailed = "Failed to start mediamtx: {0}"
    MediaMtxStopped = "MediaMtx stopped"
    MediaMtxStopFailed = "Failed to stop mediamtx: {0}"
    MediaMtxApiNotReachable = "MediaMtx API not reachable at {0} - will retry next cycle"
    MediaMtxPathAdded = "Restream path added for {0}: {1}"
    MediaMtxPathRemoved = "Restream path removed: {0}"
    MediaMtxPathSyncFailed = "Failed to sync restream path for {0}: {1}"
    MediaMtxFfmpegNotFound = "ffmpeg.exe not found at {0} - restream capture unavailable"
    MediaMtxFirewallRuleCreating = "Creating firewall rules for mediamtx restream ports (RTSP:{0}, HLS:{1})"
    MediaMtxFirewallRuleExists = "MediaMtx firewall rules already exist and are correctly configured"
    MediaMtxFirewallRuleUpdating = "MediaMtx ports changed in config - removing stale firewall rules and recreating"
    MediaMtxFirewallRuleFailed = "Failed to manage mediamtx firewall rules: {0}"
    WebServerFirewallRuleCreating = "Creating firewall rule for web server port {0}"
    WebServerFirewallRuleExists = "Web server firewall rule already exists and is correctly configured"
    WebServerFirewallRuleFailed = "Failed to manage web server firewall rule: {0}"
    WebServerUrlAclRegistering = "Registering HTTP URL ACL for web server port {0} (allows non-admin binding)"
    WebServerUrlAclExists = "Web server URL ACL already registered for port {0}"
    WebServerUrlAclFailed = "Failed to register web server URL ACL: {0}"

    # timer.ps1

    # WiFi networks store


    # Duplicate guard when adding a network

    # Copy WiFi parameters from the host computer

    # adb_device_settings.ps1 - headset settings
    SettingSoundLevel       = "Setting sound level to {0}% on {1}"
    SettingBrightness       = "Setting brightness to {0}% on {1}"
    SettingGuardianMode    = "Setting guardian mode to {0} on {1}"
    HeadsetSettingApplied  = "Setting applied successfully on {0}"
    HeadsetSettingFailed   = "Failed to apply setting on {0}"
    BlockingUpdates        = "Blocking firmware updates on {0}"
    UnblockingUpdates      = "Unblocking firmware updates on {0}"
    UpdateBlockApplied     = "Update block setting applied on {0}"
    UpdateBlockFailed      = "Failed to apply update block setting on {0}"
    StorageInfoQuery       = "Querying storage info on {0}"
    StorageInfoResult      = "Storage on {0}: {1} GB total, {2} GB used, {3} GB free ({4}% used)"
    StorageInfoError       = "Failed to parse storage info for {0}"

    # ==========================================
    # utils.ps1 - computer monitoring
    # ==========================================
    ComputerMonitoringUpdated = "Computer monitoring snapshot updated."
    ComputerMonitoringSkipped = "Computer monitoring skipped (not due yet)."

    # ==========================================
    # video_quality_automation.ps1
    # ==========================================
    QualityMonitoring          = "  Q. Video Quality Automation (VQR / VQO) "

    # ==========================================
    # Port conflict resolution (Resolve-PortConflict)
    # ==========================================
    PortConflictHeader         = "PORT CONFLICT - {0}"
    PortConflictDetails        = "Port {0}/{1} is used by {2} (PID {3})"
    PortConflictPath           = "Path: {0}"
    PortMenuIncrement          = "[1] Increment port to {0}"
    PortMenuManual             = "[2] Define new port manually"
    PortMenuKill               = "[3] Kill the process and keep port {0}"
    PortAdbMenuKill            = "[1] Kill the process (PID {0}) and keep port {1}"
    PortAdbMenuSkip            = "[2] Skip and proceed anyway"
    PortPromptDefault          = "  Choice [1]: "
    PortKillFailed             = "Could not kill PID {0}: {1}"
    PortKillSucceeded          = "Process PID {0} terminated."
    PortKillNeedsAdmin         = "Killing PID {0} ({1}) requires admin rights. A UAC prompt will appear."
    PortChanged                = "{0}: port changed from {1} to {2}."
    PortNoFreeInPool           = "No free port available in the pool ({0}-{1}). Please enter one manually."
    PortAllClear               = "All required ports are available."

    # ==========================================
    # Kiosk Screens (console_manager.ps1 - Show-SubMenu-KioskScreens)
    # NOTE: nested under one top-level key on purpose. Import-PowerShellDataFile
    # enforces a hard 500 key/value-pair limit on a single hashtable literal;
    # the en-US.psd1 top-level table was already close to that limit, so all
    # Kiosk strings live under $msg.Kiosk.* instead of flat top-level keys.
    # ==========================================
    Kiosk = @{
        ScreensTitle        = "=== KIOSK SCREENS ==="
        NoKiosksFound       = "No kiosk screens registered yet."
        StatusOK            = "OK"
        StatusCdpClosed     = "Reachable, CDP closed"
        StatusUnreachable   = "Unreachable"
        MenuAdd             = "  A. Add kiosk manually"
        MenuScan            = "  S. Scan network for kiosks"
        MenuSelectRow       = "  [1-{0}]. Manage a kiosk"
        MenuBack            = "  0. Back to main menu"
        Selected            = "Selected"
        ActionPush          = "  P. Push URL"
        ActionEdit          = "  E. Edit (Name/IP/Port)"
        ActionInfo          = "  I. Device info (advanced kiosks)"
        ActionReboot        = "  R. Reboot the kiosk PC (advanced kiosks)"
        ActionShutdown      = "  H. Shut down the kiosk PC (advanced kiosks)"
        ActionDelete        = "  D. Delete"
        ActionCancel        = "  0. Cancel"
        PushUrlPrompt       = "Enter URL to push (or W for a custom headset wall, S for a live OBS stream): "
        ExternalStreamsHeader      = "Live external streams (OBS over WHIP):"
        ExternalStreamsNone        = "No external stream is live. In OBS: Settings > Stream, Service WHIP, Server http://<this PC>:<WebRTC port>/<name>/whip"
        ExternalStreamsPick        = "Stream number to push (empty = cancel)"
        ExternalStreamsUnavailable = "External streams are not available ({0})."
        PushWallIdsPrompt   = "Headset IDs in display order, comma separated (empty = all headsets): "
        LocalhostWarning    = "This URL uses 'localhost', which resolves to the kiosk screen itself, not this PC. Suggested URL: {0}"
        LocalhostConfirm    = "Use the suggested URL instead? (Y/N): "
        PushCancelled       = "Push cancelled."
        PushSuccess         = "URL pushed successfully to kiosk {0}."
        PushFailed          = "Failed to push URL to kiosk {0}: {1}"
        EditFieldName       = "1. Name"
        EditFieldIP         = "2. IPAddress"
        EditFieldPort       = "3. Port"
        EditFieldPrompt     = "Select field to edit"
        EditNewValuePrompt  = "Enter new value for {0} (current: {1}): "
        EditSuccess         = "Kiosk {0} updated."
        DeleteConfirm       = "Delete kiosk '{0}'? (Y/N): "
        DeleteSuccess       = "Kiosk '{0}' deleted."
        DeleteCancelled     = "Deletion cancelled."
        AddIPPrompt         = "Kiosk IP address (mandatory): "
        AddIPInvalid        = "IP address is mandatory. Aborting."
        AddNamePrompt       = "Kiosk name (optional, defaults to IP): "
        AddPortPrompt       = "Kiosk port (default 9222): "
        AddPortInvalid      = "Invalid port number. Using default 9222."
        AddSuccess          = "Kiosk '{0}' added."
        InvalidChoice       = "Invalid choice."
        ScanTitle           = "=== NETWORK SCAN FOR KIOSKS ==="
        ScanNoNetworks      = "No private network detected."
        ScanSelectInterface = "Select a network interface (1-{0}): "
        ScanScanning        = "Scanning network {0} for kiosk screens..."
        ScanNoneFound       = "No kiosk screens detected on the network."
        ScanResultsHeader   = "Detected devices:"
        ScanAlreadyAdded    = "(already added)"
        ScanSelectPrompt    = "Enter the numbers of devices to add (e.g.: 1,3,5): "
        ScanNoneSelected    = "No device selected."
        ScanConfirm         = "Confirm adding these kiosks? (Y/N): "
        ScanCancelled       = "Addition cancelled."
        ScanNamePrompt      = "Friendly name for {0} (optional): "
        ScanAddSuccess      = "Kiosk(s) added successfully."
        ScanColumnDevice    = "Device"

        # Advanced kiosks (Start-KioskAgent.ps1 / Start-KioskAgent-Linux.sh).
        # A basic (v1) kiosk never reports itself, so these stay empty for it.
        AgentBadge          = "[v2]"
        AgentNone           = "This kiosk runs the basic launcher and does not report device information."
        AgentNoneHint       = "Run Start-KioskAgent on the kiosk PC to enable device info and remote power control."
        AgentStale          = "WARNING: this kiosk stopped reporting - the values below may be out of date."
        InfoTitle           = "=== KIOSK DEVICE INFO: {0} ==="
        InfoComputer        = "Computer name : {0}"
        InfoOS              = "Operating sys.: {0}"
        InfoLink            = "Network link  : {0}"
        InfoBrowser         = "Browser       : {0}"
        InfoAgent           = "Agent version : {0}"
        InfoUptime          = "Agent uptime  : {0}"
        InfoLastReport      = "Last report   : {0}"
        InfoCurrentUrl      = "Showing now   : {0}"
        PowerNotAdvanced    = "Kiosk '{0}' does not run the advanced launcher - remote power control is unavailable."
        PowerRebootConfirm  = "REBOOT the kiosk PC '{0}'? (Y/N): "
        PowerShutdownConfirm = "SHUT DOWN the kiosk PC '{0}'? It can only be powered back on physically. (Y/N): "
        PowerCancelled      = "Power action cancelled."
        PowerSent           = "Power action '{0}' sent to kiosk '{1}'."
        PowerFailed         = "Power action '{0}' failed for kiosk '{1}': {2}"
    }

    # ==========================================
    # Headset DIAG page and USB-first transport. Nested for the same reason as
    # Kiosk / Discovery: the top-level table is at the 500 key limit. Use
    # Get-MessageString -Key 'Diag.X'.
    # ==========================================
    Diag = @{
        FallbackToWifi    = "USB transport lost for {0} - retrying over WiFi ({1})."
        ScrcpyCableLost   = "USB cable removed for {0} - moving the capture to WiFi."
        ScrcpySwitchToUsb = "USB cable detected for {0} - moving the capture from WiFi to USB."
    }

    # ==========================================
    # Eye merge: both lenses stitched into one view (eye M, ADR-0025). Nested group:
    # the top-level table is at the 500 key limit. Use $msg.EyeMerge.X.
    # ==========================================
    EyeMerge = @{
        EyeMergedLabel     = "Merged (both eyes)"
        NotSupported       = "Model '{0}' has no enabled eye merge calibration - the right eye is used instead."
        Title              = "Eye merge (both eyes) - model {0}"
        StatusNone         = "Status: not calibrated"
        StatusEnabled      = "Status: calibrated, ENABLED"
        StatusDisabled     = "Status: calibrated, disabled"
        CalibrationLine    = "Calibration: angle {0} deg, shift {1},{2}, score {3}, canvas {4}x{5}, {6}"
        OptCalibrate       = "Calibrate from this headset now"
        OptToggle          = "Enable / disable the merged view for this model"
        OptExport          = "Show the shareable calibration (also copied to the clipboard)"
        OptImportClipboard = "Import a calibration from the clipboard"
        OptImportFile      = "Import a calibration from a file"
        OptViewCrop        = "Set or reset the merged crop of a view"
        CalibrateHint      = "Put the headset level and steady in the Home environment, facing far scenery, no window close to the eyes."
        CalibrateRunning   = "Capturing and measuring (about 6 seconds)..."
        CalibrateOk        = "Calibration saved: angle {0} deg, shift {1},{2}, score {3}. Preview: {4}"
        CalibrateFailed    = "Calibration failed: {0}"
        ExportCopied       = "Snippet copied to the clipboard."
        ImportOk           = "Calibration imported for model '{0}' ({1} view crop(s) applied)."
        ImportFailed       = "Import failed: {0}"
        ImportFilePrompt   = "Path of the snippet file"
        ImportCropsPrompt  = "Also apply the shared views' merged crops? (Y/N)"
        ViewPrompt         = "View number"
        CropLine           = "  {0}. {1,-12} {2} {3}"
        CropAuto           = "(automatic)"
        CropPrompt         = "Merged crop w:h:x:y on the merged canvas, A = automatic, Enter = cancel"
        CropSaved          = "Merged crop of view '{0}' saved."
        CropInvalid        = "Expected w:h:x:y (four whole numbers) or A."
        OptViewDepth       = "Merge depth of a view (far, or a distance in metres)"
        OptBaseEye         = "Main eye of a view (switch L/R)"
        DepthLine          = " [{0}] {1,-14} {2}"
        DepthFar           = "far"
        DepthPrompt        = "Depth in metres (0.3 to 100, e.g. 0.75), F = far"
        DepthInvalid       = "Expected a distance between 0.3 and 100 metres, or F."
        DepthSaved         = "Merge depth of view '{0}' saved - merged streams restart with it."
        BaseEyeSaved       = "Main eye of view '{0}' is now {1} - merged streams restart with it."
        NoModel            = "This headset has no known model yet - it must be connected at least once."
        Toggled            = "Merged view for '{0}' is now {1}."
        TransparentOption  = "Transparent outside the lenses for view '{0}' (web pages / OBS): {1}"
        TransparentToggled = "Transparent outside the lenses for view '{0}' of '{1}' is now {2}."
        TransparentNoView  = "View '{0}' is not defined for model '{1}' in config.json - it cannot carry the option."
        FpsSetTo30         = "Merged view: frame rate set to 30 fps (merging both eyes costs CPU in proportion to the frame rate)."
        FpsWarning         = "Merged view at {0} fps: merging both eyes costs CPU in proportion to the frame rate, per headset. 30 fps is recommended."
        FpsConfirm         = "Keep this frame rate anyway? (Y/N)"
        IpdLine            = "Lens position: working on {0} mm (headset is at {1} mm, {2})"
        OptIpd             = "Lens position (IPD): choose the position to calibrate / tune, or detect it again"
        IpdCurrent         = "Headset lens position: {0} mm ({1})"
        IpdPrompt          = "Position number to set manually, A = detect from the headset, Enter = cancel"
        IpdSet             = "Lens position set to {0} mm (held until the lenses are moved again)."
        IpdAutoOk          = "Lens position detected from the headset: {0} mm."
        IpdAutoFailed      = "Could not read the lens position from the headset ({0})."
        CalibrateFramesPrompt = "Frames to capture, 1 to 5 (3 is best: look slowly up, down, left and right between them; Enter = 1)"
    }
    # Stream benchmark console menu (stream_benchmark.ps1, Show-SubMenu-Benchmark).
    # Nested group: the top-level table is at the 500 key limit. Use $msg.Benchmark.X.
    Benchmark = @{
        Title          = "=== Stream benchmark ==="
        Intro          = "Measures CPU, every GPU and memory for each capture option of ONE headset, plus the frames the stream really delivers."
        PickHeadset    = "Select the headset to benchmark (Q = back)"
        NotReady       = "Headset '{0}' is not reachable (ping {1}, ADB {2}) - it must be on, with ADB over USB or WiFi."
        AlreadyRunning = "A benchmark is already running."
        MenuRun        = "[1] Run a benchmark"
        MenuReco       = "[R] Recommendations"
        MenuClear      = "[X] Clear stored results"
        MenuBack       = "[0] Back"
        HintSingle     = "Number (Enter = default *)"
        HintMulti      = "Numbers, comma-separated (Enter = defaults *)"
        ValuesLine     = "Suggested values: {0}   (default: {1})"
        HintValueSingle = "Value (Enter = default)"
        HintValueMulti = "Values, comma-separated (Enter = default)"
        ModelLine      = "Model of the last benchmark: {0}"
        ModelPrompt    = "Enter = that model, or type a headset ID to use its model"
        EncCpu         = "CPU (software)"
        PromptEncodings = "Encoding (CPU and/or graphics cards)"
        PromptCodecs   = "Re-encode codec"
        PromptBitrates = "Capture bitrate (Mb/s)"
        PromptFps      = "Frame rate (FPS)"
        PromptEyes     = "Eye"
        PromptView     = "View"
        PromptReencode = "Re-encode bitrate (Mb/s)"
        PromptReencodeFps = "Re-encode FPS (values above the capture FPS are skipped)"
        PromptStreams  = "Parallel captures of the same headset, maximum (simulates several headsets; total capture bitrate capped at {0} Mb/s)"
        SecGeneral     = "General - applies to every test"
        SecCapture     = "Headset capture - scrcpy"
        SecReencode    = "Re-encoding and streaming - ffmpeg (swapped without restarting the capture)"
        ConfigTag      = "(current configuration)"
        CurrentLine    = "Current configuration: {0}"
        EstimateCaptures = "{0} capture(s); inside one capture only ffmpeg is swapped:"
        ScenarioLine   = "Scenario: {0}, {1}, {2} fps, {3} Mb/s - re-encode {4} fps, {5} Mb/s, {6} {7}"
        ScenarioPick   = "[1-{0}] use a proposal as the scenario, [A] apply the scenario to the global configuration, Enter = back"
        NoChange       = "Nothing to change: the configuration already uses these settings."
        PromptMaxSize  = "Max capture size in px (0 = native)"
        EyeSingle      = "Single eye"
        EyeMerged      = "Merged eyes"
        NativeSize     = "0 (native)"
        PlanFailed     = "Cannot build the test list: {0}"
        NeedBenchmark  = "Please run first a benchmark."
        RecoHeadsets   = "Number of headsets streaming at the same time (Enter = 1)"
        RecoMaxCpu     = "Max CPU % (Enter = {0})"
        RecoMaxGpu     = "Max GPU % (Enter = {0})"
        EstHeader      = "Estimate for {0} headset(s) of model '{1}'"
        Ok             = "OK"
        Over           = "OVER"
        EstResource    = "  {0}: {1}% predicted, limit {2}% - {3}"
        EstRam         = "  Memory: {0} GB"
        EstMax         = "  Max headsets under the limits: {0}"
        EstWifi        = "  Capture traffic (WiFi) in total: {0} Mb/s, re-encode per viewer: {1} Mb/s"
        EstMeasured    = "  These exact settings were measured."
        EstInterpolated = "  FPS / bitrate interpolated between measured values."
        NoProposal     = "No measured configuration fits these limits."
        ProposalsHeader = "Proposals"
        ProposalLine   = "      {0}  CPU {1}%  {2}  RAM {3} GB  max headsets {4}"
        ProposalPick   = "Apply a proposal [1-{0}] (Enter = none)"
        NoHeadsetOfModel = "No registered headset of model '{0}'."
        WhichHeadsets  = "Headset IDs to apply to, comma-separated (Enter = all)"
        Changes        = "Changes:"
        ApplyConfirm   = "Apply these changes? (Y/N)"
        Applied        = "Settings applied."
        ApplyFailed    = "Could not apply: {0}"
        ClearConfirm   = "Delete the stored benchmark results of '{0}'? (Y/N)"
        Cleared        = "Stored results of '{0}' deleted."
        ClearFailed    = "Could not delete the stored results."
        MeasureChoice  = " Measure window per test: [1] 10 s   [2] 20 s   [3] 40 s   (Enter = 20 s)"
        Estimate       = "{0} test(s) on '{1}', estimated duration {2}."
        StopWarning    = "All current streams ({0} running) will be disconnected during the benchmark and restarted afterwards."
        Confirm        = "Start the benchmark? (Y/N)"
        CancelHint     = "Press Q to cancel (the current test is stopped and the streams restart)."
        Cancelling     = "Cancelling - stopping the current test..."
        Progress       = "Test {0}/{1} - {2} - {3} - about {4} remaining"
        Finished       = "Benchmark {0}: {1} result(s)."
        Failed         = "Benchmark failed: {0}"
        ExportPrompt   = "Export the results to CSV? (Y/N)"
        Exported       = "Results saved to {0}"
        NoResult       = "No benchmark result to show."
        MenuParallel   = "[P] Parallel check (same stream on several headsets)"
        MenuParallelLast = "[L] Show the last parallel check"
        PromptSet      = "Test set"
        SetTypical     = "[1] Typical tests (matrix sizes x 1/2/4 captures on every encoder and both codecs + one change at a time - most precise, about an hour)"
        SetQuick       = "[2] Typical (quick) (matrix sizes x 1/2/4 captures on the configured encoder, other encoders at 1 capture + one change at a time)"
        SetCustom      = "[3] Custom grid"
        SetChoice      = "Choice (Enter = 2)"
        ModeModel      = "Mode: model (any combination predicted)"
        ModeMeasured   = "Mode: measured values only"
        ModelHeader    = "Model (measured points and fit error per resource):"
        ModelFamily    = "  {0}: {1} point(s){2}, CPU error {3}, GPU error {4}"
        ModelMerged    = ", merged"
        EstResourceBand = "  {0}: {1}% +/- {2}% (limit {3}%) {4}"
        EstPicture     = "  Picture: {0} x {1} px"
        WarnRange      = "  Warning: outside the measured range - extrapolated, run a benchmark covering it."
        WarnFps        = "  Warning: the frame rate fell under 90% of the target at this load in the tests."
        WarnCap        = "  NVENC session limit: {0}"
        ProposalLineBand = "      {0}  CPU {1}% +/- {2}%  {3}  RAM {4} GB  max headsets {5}"
        ParTitle       = "=== Parallel check ==="
        ParNoneReady   = "No headset is ready (ping and ADB must both answer)."
        ParWhich       = "Headset IDs to stream, comma-separated (Enter = all ready)"
        ParDefaults    = "Settings: encoding {0}, codec {1}, {2} FPS, capture {3} Mb/s"
        ParCustomize   = "Enter = these settings, C = change them"
        ParAskEncoding = "Encoding cpu or gpu:N (Enter = {0})"
        ParAskCodec    = "Codec h264 or h265 (Enter = {0})"
        ParAskFps      = "Frame rate (Enter = {0})"
        ParAskMbps     = "Capture bitrate in Mb/s (Enter = {0})"
        ParEstimate    = "{0} headset(s) will stream at the same time."
        ParConfirm     = "Start the parallel check? (Y/N)"
        ParProgress    = "Headset {0}/{1} - {2}"
        ParNoResult    = "No parallel check stored."
        ParSettingsLine = "Parallel check: encoding {0}, codec {1}, {2} FPS, {3} Mb/s, re-encode {4} Mb/s ({5})"
        ParWholeCpu    = "Whole-PC CPU during the check: {0}%"
        ParNotStarted  = "stream did not start"
        ParRatioHint   = "Ratio 1.0 = the model holds; above about 1.2 = parallel streams cost more than predicted."
    }

    # Groups moved out of the top level (S1-5): the top-level hashtable is capped at 500 keys.
    Scrcpy = @{
        StartRequested = "Capture start of {0} requested from the monitor."
        OptionsTitle = "== SCRCPY OPTIONS PER HEADSET =="
        OptionsSelectHeadset = "Select a headset ID to edit its scrcpy options (0 to return)"
        OptionsCurrentProfile = "Current profile : {0} -> Eye:{1} | Audio:{2} | FPS:{3} | Bitrate:{4}M"
        OptionsMenu = "[1] Eye side  [2] Audio  [3] Max FPS  [4] Bitrate (Mbps)  [0] Back"
        OptEyeLabel = "Eye side"
        OptAudioLabel = "Audio"
        OptFPSLabel = "Max FPS"
        OptBitrateLabel = "Bitrate (Mbps)"
        OptTableHeader = "Option           : Current value"
        OptionsEnterOption = "Option"
        OptionsEye = "Eye side (L=Left / R=Right / M=Merged both eyes), current: {0}"
        OptionsAudio = "Audio (D=Duplicate / N=No audio), current: {0}"
        OptionsFPS = "Max FPS (number), current: {0}"
        OptionsBitrate = "Bitrate in Mbps (number), current: {0}"
        OptionsSaved = "Profile saved for {0}: {1}"
        OptionsInvalidEye = "Invalid eye side. Enter L, R or M."
        OptionsInvalidAudio = "Invalid audio mode. Enter D or N."
        OptionsInvalidNumber = "Invalid value. Enter a positive integer."
        ProcessesFound = "Found {0} scrcpy processes"
        ProcessChecking = "Checking scrcpy process ID {0} at path {1}"
        ProcessCmdLine = "Found scrcpy process with command line: {0}"
        LookingFor = "Looking for IPAddress: {0} and ADBPort: {1}"
        RunningFor = "scrcpy is running for {0} ({1})"
        CheckingAdb = "Checking ADB connection for {0}"
        ExecError = "Error during execution: {0}"
        ModelDetected = "Model detected: {0}"
        ModelUnknown = "Model not recognized, no cropping applied."
        InvalidProfile = "Invalid scrcpy profile '{0}', using defaults. Expected format: [L/R]-[D/N]-FPS-BW (e.g. R-N-45-20)"
        NotFound = "scrcpy.exe not found at {0}"
        Recording = "Recording active session in {0}"
        AlreadyRunning = "Scrcpy is already running for {0}, skipping launch."
        EncoderFallback = "{0}: the GPU refused an encode session for {1} (session limit reached?) - this stream is re-encoded on the CPU ({2}) instead."
        Launching = "Launching scrcpy with arguments: {0}"
        LaunchError = "Error launching scrcpy: {0}"
        CheckHeadset = "Checking if the headset is connected and ready to start scrcpy: {0} ({1})"
        CheckProcess = "Checking scrcpy process for headset {0} ({1})"
        ProcessFound = "Scrcpy process found for this headset: {0}"
        RecordingChanged = "Recording option changed for {0}, restarting scrcpy..."
        PipelineDead = "Stream pipeline missing or dead for {0} (ffmpeg pusher not running in this process), restarting scrcpy..."
        OptionsChanged = "Scrcpy parameters changed for {0} ({1}), restarting..."
        Restarting = "Restarting scrcpy for headset {0}"
        StopTimeout = "scrcpy did not exit cleanly for {0} - force killing (recording may be incomplete)"
        StopForHeadset = "Scrcpy stopped for headset: {0}"
        ServerFileCopied = "Scrcpy server file copied."
        IconFileCopied = "Scrcpy icon file copied."
    }
    Wifi = @{
        ConfigFailed = "Failed to configure WiFi: {0}"
        ConnectSuccess = "WiFi connected to '{0}' on {1}"
        ConnectFailed = "WiFi connection to '{0}' failed on {1}: {2}"
        PasswordNotFound = "No password found for SSID '{0}' in WiFi store"
        IpDetected = "WiFi IP detected: {0}"
        ADBActivation = "== WIFI ADB ACTIVATION FROM USB =="
        NetworksFileCorrupt   = "WiFi networks file is corrupt or unreadable. Deleting and starting fresh."
        NetworksSaved         = "WiFi networks saved ({0} entries)."
        NetworkAdded          = "WiFi network '{0}' added."
        NetworkUpdated        = "WiFi network '{0}' updated."
        NetworkRemoved        = "WiFi network '{0}' removed."
        NetworkNotFound       = "WiFi network '{0}' not found."
        NetworksTitle         = "== KNOWN WIFI NETWORKS =="
        NetworksEmpty         = "No known WiFi networks saved."
        NetworkSsidPrompt     = "Enter SSID (network name): "
        NetworkPasswordPrompt = "Enter password: "
        NetworksManage        = " W. Manage known WiFi networks"
        NetworkPreferred   = "WiFi network '{0}' set as preferred."
        NetworkAlreadyPref = "WiFi network '{0}' is already the preferred network."
        NetworkSetPref     = "Set as preferred"
        NetworkDuplicate        = "WiFi network '{0}' is already recorded with a different password."
        NetworkUnchanged        = "WiFi network '{0}' is already recorded with the same password. Nothing changed."
        NetworkOverwritePrompt  = "Replace the stored password? (Y/N): "
        PcCopyOption      = "  P. Use this computer's WiFi"
        PcDetected        = "WiFi network detected on this computer: '{0}'"
        PcNotDetected     = "No active WiFi connection detected on this computer."
        PcPasswordMissing = "Password could not be read for '{0}'. Please enter it manually."
        PcUseConfirm      = "Save these WiFi parameters? (Y/N): "
        NoNetworkConfigured   = "No WiFi network configured. Add one via the WiFi Networks menu (W)."
        HeadsetOnKnownNetwork = "Headset is already connected to known network '{0}'."
    }
    Vqa = @{
        EnabledVQO              = "VQO auto-apply enabled."
        DisabledVQO             = "VQO auto-apply disabled."
        RecommendationApplied   = "VQA recommendation applied (direction: {0})."
        Restored                = "VQA: original parameters restored."
        WarningThresholdExceeded= "CPU/GPU above mitigation threshold - quality reduction recommended."
        HistoryReset            = "VQA: per-session history reset."
        InvalidApiResponse      = "VQA: mediamtx API returned invalid response."
    }
    Timer = @{
        Started          = "Timer started for headset {0} ({1}s, {2} mode)"
        Stopped          = "Timer stopped for headset {0}"
        Expired          = "Timer expired for headset {0}"
        FilesInitialized = "Timer files initialized ({0} headsets)"
        FolderCreated    = "Timer folder created: {0}"
    }

    Features = @{
        Menu      = "Features (turn on / off)"
        Title     = "FEATURES"
        kiosks    = "Kiosk screens"
        talk      = "Talk (operator voice)"
        vqa       = "Video quality automation"
        apps      = "Applications management"
        On        = "on"
        Off       = "off"
        TurnedOn  = "{0}: turned on."
        TurnedOff = "{0}: turned off. Its menus, buttons and background jobs are gone, its data is kept."
        Failed    = "Not saved: {0}"
        Hint      = "Press 1 to 4 to turn a feature on or off. No restart needed."
    }
    Shortcuts = @{
        Title        = "SHORTCUTS"
        Desktop      = "Desktop shortcut"
        Startup      = "Start with Windows (Startup folder shortcut)"
        On           = "present"
        Off          = "absent"
        Created      = "Shortcut created: {0}"
        Removed      = "Shortcut removed."
        Failed       = "Shortcut failed: {0}"
        Hint         = "Press 1 or 2 to create or remove a shortcut named 'VR Headset Manager v<version>'."
    }
    AdbWifi = @{
        AutoEnableNoUsb       = "No USB headset detected."
        TlsUnsupportedBrand   = "ADB over TLS (Wireless debugging) is not supported on {0} headsets: the firmware cannot show the confirmation dialog. Use classic WiFi ADB (adb tcpip) instead."
        AutoEnableApkMissing  = "ADB auto-enable APK not found: {0}"
        AutoEnableInstalling  = "Installing the ADB auto-enable app on {0} ..."
        AutoEnableStep        = "ADB auto-enable app - {0}: {1}"
        AutoEnableDone        = "ADB auto-enable app installed and configured. WiFi ADB over TLS will be re-enabled at every boot."
        AutoEnableUninstalled = "ADB auto-enable app uninstalled from {0}."
        AutoEnableFailed      = "ADB auto-enable app: one or more steps failed - {0}"
        AutoEnableRetired     = "ADB Auto Enable is replaced by the VRHM Companion and is no longer installed (apk.adbAutoEnableOffered in config.json offers it again)."
        Switched              = "Switched {0} from {1} to {2} WiFi ADB."
        PreferredUnavailable  = "{2} WiFi ADB cannot be enabled on {0} ({3}): it stays on {1} until the preferred mode changes, the headset reboots or the app restarts."
        PreferenceChanged     = "WiFi ADB mode settings changed (preferred: {0}) - re-checking every headset and capture."
        SwitchDeferred        = "{0} is on TLS WiFi ADB while capturing: the switch to classic waits until the capture stops (scrcpy.usb_switch_mode = {1})."
        ScrcpyModeSwitch      = "WiFi ADB of {0} is now {2} - moving the capture from {1}."
        ScrcpyEndpointLost    = "WiFi ADB endpoint {1} of {0} is gone - restarting the capture."
        MenuClassic           = "  1. Classic (adb tcpip, port {1})  - {0}"
        MenuTls               = "  2. ADB over TLS (Wireless debugging)  - {0}"
        MenuPreferred         = "  3. Preferred mode  - {0} (in use: {1})"
        MenuHint              = "  The preferred mode is used whenever the headset answers in it; the other mode is the fallback."
        MenuEnabled           = "enabled"
        MenuDisabled          = "disabled"
        MenuSaved             = "ADB WiFi modes saved. VRMonitor applies them on its next slow tick."
        MenuSaveFailed        = "ADB WiFi modes: config.json not updated - {0}"
        MenuInfoSource        = "  4. Information source  - {0}"
        InfoSourceCompanion   = "VRHM Companion (push)"
        InfoSourceTls         = "ADB over TLS"
        InfoSourceClassic     = "Classic ADB (port {0})"
        InfoSourceHint        = "  Companion = the headset app pushes battery/temperature/apps; TLS/Classic = VRHM reads them over ADB."
    }

    # VRHM Companion app install/provision (ADR-0042; console Add-headset C, web add-headset).
    Companion = @{
        BootModeSynced = "Companion on {0}: boot ADB mode set to {1} (global change)"
        CapLabel       = "Companion"
        CapLine        = "{0} - foreground: {1} - controllers: {2} - thermal: {3}"
        OwnerLabel     = "Companion owner"
        OwnerOurs      = "this server"
        OwnerForeign   = "ANOTHER VRHM server {0}- press C to attach it to this server"
        OwnerUnknown   = "not known yet"
        VersionOlder   = "Companion {0} is older than the bundled {1} - press C to update"
        VersionNewer   = "Companion {0} is newer than the bundled {1}"
        ReattachConfirm = "Attach the companion of {0} to THIS server? The other server will lose this headset. (Y/N)"
        ReattachTokenFailed = "Could not send the token over ADB"
        ReattachIncomplete = "Token sent, but the companion did not accept the new report address yet"
        Reattached     = "Companion on {0}: re-attached to this server ({1})"
        ReattachDone   = "Companion of {0} is now attached to this server."
        ReattachFailed = "Re-attach failed for {0}: {1}"
        UpdateConfirm  = "Update the companion of {0} to the bundled version? (Y/N)"
        UpdateDone     = "Companion of {0} updated."
        UpdateFailed   = "Companion update failed for {0}: {1}"
        CompanionOk    = "Companion of {0} is attached to this server and up to date."
        ApproveUnreachable    = "The companion app does not answer on this headset."
        ApproveReadFailed     = "The companion did not return its list of trusted computers."
        ApproveBadFingerprint = "Not a key fingerprint (16 hex bytes, e.g. 4B:B2:...)."
        ApproveNoPcKey        = "This PC has no adb key yet (start the adb server once)."
        ApproveChangeFailed   = "The change was not accepted by the companion ({0})."
        ApproveTitle          = "COMPANION AUTO-APPROVE"
        ApproveSubtitle       = "VRHM > {0} > Companion auto-approve"
        ApproveHint           = "The companion clicks 'Allow' on the debugging popup only for the computers listed here."
        ApproveSwitch         = "Auto-approve"
        ApproveOn             = "On"
        ApproveOff            = "Off"
        ApproveThisPc         = "This PC key"
        ApproveThisPcTag      = "(this PC)"
        ApproveTrustedHeader  = "Trusted computers ({0})"
        ApproveNone           = "No computer trusted."
        ApproveMenuToggle     = "Turn auto-approve on / off"
        ApproveMenuAddPc      = "Trust this PC"
        ApproveMenuAdd        = "Trust another computer (type its key fingerprint)"
        ApproveMenuRemove     = "Remove a trusted computer"
        ApproveMenuClear      = "Remove every trusted computer"
        ApproveMenuReload     = "Read again"
        ApprovePromptFp       = "Key fingerprint (16 hex bytes, e.g. 4B:B2:...)"
        ApprovePromptRemove   = "Number of the computer to remove"
        ApproveClearConfirm   = "Remove every trusted computer from {0}? Auto-approve then approves no computer. (Y/N)"
        ApproveSaved          = "Saved."
        ApproveReading        = "Reading the companion of {0}..."
        RefreshLine    = "{0} Hz{1}"
        RefreshForced  = " (forced)"
        PowerLabel     = "Power"
        PowerLine      = "Power source {0} - battery {1}"
        PowerUnplugged = "unplugged"
        PowerUnknown   = "-"
        InstallDone    = "VRHM Companion installed and provisioned."
        InstallFailed  = "VRHM Companion install failed: {0}"
        InstallNoUsb   = "No USB headset detected. Connect a headset over USB first."
        Installing     = "Installing the VRHM Companion on {0}..."
        NoUsb          = "No USB headset detected"
        ApkNotFound    = "VRHM Companion APK not found at {0}"
        InvalidPackage = "Invalid package name: {0}"
        InstallStepFailed = "install failed: {0}"
        UninstallRefused  = "Refused: {0} is not a managed headset ADB tool"
        ModeForcedClassic = "ADB over TLS is not supported on this brand: CLASSIC mode used"
        SkippedWifiTarget = "skipped (WiFi target)"
        NotVerified    = "not verified"
        StepFailed     = "failed"
        StepProvisioned = "provisioned"
        SerialUnreadable = "serial not readable over adb"
        StepRequested  = "requested"
        StepKeys       = "{0} key(s)"
        NoAdbKey       = "no adb key fingerprint (run the adb server once)"
        Revived        = "Companion on {0}: app was stopped, revived over ADB (service start, power allowlist, accessibility re-bound)"
        TokenHealed    = "Companion on {0}: token re-sent over ADB after repeated rejected pushes (token {1}, serial {2})"
        SerialHealed   = "Companion on {0}: adb serial re-sent over ADB (the app was matched by address only) - {1}"
        Adopt          = "Adopt"
        AdoptCancel    = "Cancel"
        TileForeign    = "Companion attached to another VRHM server"
        InstallBusy    = "Another Companion install is running, try again in a minute"
        AutoLabel      = "Auto-update"
        AutoOn         = "Companion auto-update ON for {0}."
        AutoOff        = "Companion auto-update OFF for {0}."
        AutoInstalling = "Installing {0}..."
        AutoUpdating   = "Updating {0}..."
        AutoWaiting    = "{0} waiting: {1}"
        AutoRetry      = "{0} will be tried again: {1}"
        AutoFailed     = "{0} failed: {1}"
        AutoForeign    = "attached to another VRHM server, adopt it to update it"
        AutoRemoveAe   = "Removal of ADB Auto Enable"
        AutoWhyOwner   = "the Companion does not say which server it belongs to"
        AutoWhyNoAnswer = "the Companion does not answer yet"
        AutoWhyVoice   = "a voice session is live"
        AutoWhyBenchmark = "a benchmark is running"
        AutoWhyUsb     = "USB is busy"
        AutoWhyOffline = "the headset went offline"
        AutoBlocked    = "Companion on {0} is attached to another VRHM server: left alone"
        AutoStart      = "Companion on {0}: {1} started"
        AutoDone       = "Companion on {0}: {1} done"
        AutoPartial    = "Companion on {0}: some steps failed: {1}"
        AutoAttemptFailed = "Companion on {0}: {1} failed (try {2} of {3}): {4}"
        TokenEpochForeign = "Companion on {0} uses token epoch {1}, newer than this server ({2}): it belongs to another VRHM database. Not healed automatically."
    }

    # Application update (console Config > U, web Updates accordion; spec S12 / S13).
    Update = @{
        MenuOption          = "Application update"
        Title               = "APPLICATION UPDATE"
        Subtitle            = "VRHM > Config > Application update"
        Installed           = "Installed: {0}, type {1}, commit {2}"
        InstalledDev        = "development build"
        CommitNone          = "none"
        CheckNow            = "Checking the release list ..."
        CatalogOffline      = "Release list unavailable: {0}"
        NoUpdate            = "No newer release is available."
        ReleaseLine         = "  {0}  {1,-6}  {2,-10}  {3}"
        Reachable           = "reachable"
        NeedsFirst          = "needs {0} first"
        Unreachable         = "not reachable"
        Prerelease          = "pre-release"
        Major               = "MAJOR"
        Minor               = "MINOR"
        ChooseRelease       = "Release number to install (Enter = cancel): "
        NoReachable         = "No release can be installed from here."
        Hops                = "Hops: {0}"
        Breaking            = "Breaking changes: {0}"
        ConfirmApply        = "The application restarts after the update. Continue? (Y/O/N): "
        Staged              = "Update to {0} staged. It is applied when the application restarts."
        RestartHint         = "Restart the application with 00 on the main screen to apply it."
        Restarting          = "The application is restarting."
        Failed              = "Update refused or failed: {0}"
        DevAvailable        = "Dev mode is available: local changes can be applied."
        DevBlocked          = "Dev mode is blocked: {0}"
        DevReasonDevTree    = "this is a development tree"
        DevReasonOffline    = "release list unavailable (offline)"
        DevReasonNoCommit   = "the installed build has no commit"
        DevReasonNewerRelease = "a newer release exists"
        DevReasonNotUpdatable = "the installed version is not updatable"
        DevReasonOther      = "unavailable ({0})"
        DevNotAvailable     = "Dev mode is not available in this version."
        DevCounts           = "Changed: {0}   Added: {1}   Removed: {2}"
        DevWarn             = "Warning: {0}"
        DevBlockedBy        = "Blocked: {0}"
        LocalEdits          = "Local edits (overwritten by the dev update):"
        DevNoChanges        = "No local change to apply."
        ZipPrompt           = "Path of the release zip (Enter = cancel): "
        ZipNotFound         = "File not found: {0}"
        ZipNoManifest       = "This zip has no release.json manifest."
        ZipInfo             = "Zip release {0}, type {1}"
        ZipPrerelease       = "This is a pre-release."
        RecordingActive     = "A recording is active: stop the recordings before updating."
        ImportTitle         = "IMPORT FROM A PREVIOUS INSTALLATION"
        ImportNotAvailable  = "Import from a previous installation is not available in this version."
        ImportPathPrompt    = "Folder of the previous installation (Enter = cancel)"
        ImportNotInstall    = "Not a VR HEADSET MANAGER installation (no config\config.json and no data\vrhm.db): {0}"
        ImportItemsPrompt   = "Items to import, numbers separated by commas (Enter = all): "
        ImportItem_headsets = "Headsets"
        ImportItem_profiles = "Scrcpy profiles"
        ImportItem_crops    = "View crops"
        ImportItem_recording = "Recording settings"
        ImportItem_kiosks   = "Kiosks"
        ImportItem_apps     = "Apps and favourites"
        ImportItem_wifi     = "WiFi networks"
        ImportReport        = "Import report: {0}"
        ImportDone          = "Import finished."
        StateTitle          = "LAST UPDATE JOB"
        StateNone           = "No update job has been recorded."
        StatePhase          = "Phase: {0}"
        StateMessage        = "Message: {0}"
        PressKey            = "Press any key to continue."
        MenuCheck           = "Check the release list"
        MenuUpdate          = "Update to a release"
        MenuDev             = "Dev mode (apply local changes)"
        MenuZip             = "Install from a zip file"
        MenuImport          = "Import from a previous installation"
        MenuState           = "Show the last update job"
        MenuConfigChanges   = "Pending configuration changes ({0})"
        CfgTitle            = "Configuration changes made by this update:"
        CfgRetire           = "{0} is no longer used and will be removed (current value: {1})"
        CfgRename           = "{0} is renamed to {1}, value kept: {2}"
        CfgSet              = "{0}: new recommended value {1} (current: {2})"
        CfgSetPrompt        = "Use the new value? Y = new value, N = keep current (Enter = {0})"
        CfgChoose           = "{0}: choose a value"
        CfgOption           = "    {0}. {1} {2}"
        CfgKeepOption       = "    K. Keep current: {0}"
        CfgChoosePrompt     = "Your choice (Enter = {0})"
        CfgReason           = "    ({0})"
        CfgNone             = "No configuration change is waiting for a decision."
        CfgApplied          = "Configuration updated: {0}"
        CfgNothingChanged   = "Choices saved, nothing to change in the configuration."
        CfgFailed           = "Configuration change failed: {0}"
        CfgPendingTitle     = "The installed version proposes configuration changes:"
        MenuInstalled       = "Installed: {0}"
        Cancelled           = "Cancelled."
        InvalidChoice       = "Invalid choice."
    }

    # Console screens (console_manager.ps1 + console_ui.ps1): main "cockpit" screen, headset
    # panel, help screen and the restyled sub-menus.
    Console = @{
        Title             = "VR HEADSET MANAGER"
        Monitor           = "Monitor"
        Web               = "Web"
        MediaMtx          = "MTX"
        Off               = "off"
        On                = "on"
        LoadLine          = "CPU {0}%  GPU {1}%  RAM {2}%"
        LoadUnknown       = "CPU / GPU: no data yet"
        RecDrive          = "REC {0} {1} GB free"
        RecDriveLow       = "REC {0} {1} GB free - LOW"
        ColId             = "ID"
        ColHeadset        = "HEADSET"
        ColLink           = "LINK"
        ColBattery        = "BAT"
        ColCast           = "CAST"
        ColAuto           = "AUTO"
        ColRec            = "REC"
        ColProfile        = "PROFILE"
        LinkOffline       = "offline"
        LinkPingOnly      = "no ADB"
        LinkUnknownIp     = "no IP"
        CastLive          = "LIVE"
        CastIdle          = "idle"
        CastStarting      = "start"
        NoHeadsets        = "No headset registered yet - press H to add one."
        DbDown            = "Database not reachable (is drive {0} available?) - last known list shown, retrying."
        GroupHeadsets     = "HEADSETS"
        GroupStreams      = "STREAMS"
        GroupSite         = "SITE"
        GroupSystem       = "SYSTEM"
        TileHeadsets      = "Headsets"
        TileDiscovered    = "Discovered"
        TileApps          = "Apps"
        TileAutoCast      = "Auto-cast"
        TileProfiles      = "Profiles"
        TileRecording     = "Recording"
        TileKiosks        = "Kiosks"
        TileWeb           = "Web monitor"
        TileInternet      = "Internet"
        TileServices      = "Services"
        TileConfig        = "Config"
        TileFiles         = "Files/logs"
        TileQuality       = "Quality"
        FooterQuick       = "<id> open headset   <id>x kill   <id>s start   <id>r rec   <id>a auto-cast"
        FooterSystem      = "F1/? help   F5 reload   0 quit   00 restart   "
        FooterShutdown    = "000 shut down PC"
        UnknownCommand    = "Unknown command '{0}' - press F1 for help."
        UnknownHeadset    = "No headset with ID {0}."
        UnknownSuffix     = "Unknown action '{1}' for headset {0} - use x, s, r or a."
        Reloading         = "Reloading modules and configuration..."
        PressAnyKey       = "Press any key to continue..."
        Back              = "0 / Esc  back"
        Stopping          = "Stopping the capture of {0}..."
        CastStopped       = "Capture of {0} stopped."
        CastStopRestart   = "Capture of {0} stopped - auto-cast is ON, so it restarts. Type {1}a to turn auto-cast off."
        CastNotRunning    = "{0}: no capture was running."
        CastStopFailed    = "{0}: the capture could not be stopped."
        CastStartPingKo   = "{0} does not answer ping ({1}) - capture not started."
        AutoCastOn        = "Auto-cast ON for {0}."
        AutoCastOff       = "Auto-cast OFF for {0} - a running capture keeps running ({1}x stops it)."
        RecOn             = "Recording ON for {0}."
        RecOff            = "Recording OFF for {0}."
        RecLow            = "Recording refused: drive {0} has {1} GB free (minimum {2} GB). Change scrcpy.recordFolder or scrcpy.recordMinFreeSpaceGB."
        ActionFailed      = "Action failed for {0} - see the log."
        WebOpened         = "Web monitor opened in the browser."
        PanelTitle        = "HEADSET {0}  -  {1}"
        PanelSubtitle     = "VRHM > Headsets > {0}"
        PanelModel        = "Model"
        PanelSerial       = "Serial"
        PanelAddress      = "Address"
        PanelLink         = "Link"
        PanelBattery      = "Battery"
        PanelTemp         = "Temp"
        PanelApp          = "App"
        PanelCast         = "Capture"
        PanelAuto         = "Auto-cast"
        PanelRec          = "Recording"
        PanelProfile      = "Profile"
        PanelGroupCapture = "CAPTURE"
        PanelGroupSetup   = "SETTINGS"
        PanelGroupDevice  = "DEVICE"
        PanelAutoCast     = "Auto-cast on/off"
        PanelStart        = "Start now"
        PanelKill         = "Kill capture"
        PanelRecord       = "Recording on/off"
        PanelProfileEdit  = "Stream profile"
        PanelEyeMerge     = "Eye merge"
        PanelRefreshRate  = "Refresh rate"
        PanelSession      = "Session settings"
        SessionTitle      = "SESSION SETTINGS"
        SessionSubtitle   = "VRHM > Headset {0} > Session settings"
        SessionNote       = "Session only: these settings are lost when the headset restarts. With re-apply on, VRHM puts them back by itself after each restart."
        SessionReapply    = "Re-apply after reboot"
        SessionDoubleTap  = "Side double tap (passthrough)"
        SessionWideMotion = "Hand tracking wide-motion mode"
        SessionGuardian   = "Guardian pause"
        SessionProx       = "Proximity sensor (off = headset stays awake)"
        SessionSharpening = "Image sharpening"
        SessionSharpOff   = "off"
        SessionSharpFcas  = "FidelityFX CAS"
        SessionSharpMqsr  = "Meta Quest Super Resolution"
        SessionSharpOther = "other value"
        SessionDisabled   = "disabled"
        SessionEnabled    = "enabled"
        SessionUnknown    = "unknown"
        SessionNoAdb      = "Could not connect to {0} over ADB."
        SessionDone       = "{0}: {1}"
        SessionFailed     = "The headset did not accept the change."
        SessionPico       = "Session settings are only available on Meta Quest headsets."
        KeepAwake         = "Keep headset awake"
        KeepAwakeNoAdb    = "No session settings (no ADB link): only the keep-awake switch is available."
        KeepAwakeDone     = "{0}: {1} (applied via {2})"
        KeepAwakeSaved    = "Saved, but not applied now: {0}. It is applied when the headset is reachable."
        KeepAwakeViaCompanion = "companion app"
        KeepAwakeViaAdb   = "ADB"
        PanelLaunchApp    = "Launch app"
        LaunchAppRunning  = "Running: {0}  -  [K] kill it"
        LaunchAppKilling  = "Killing '{0}' on {1}..."
        LaunchAppKilled   = "App killed."
        LaunchAppKillFail = "Failed to kill the app."
        PanelPushWifi     = "Push WiFi"
        PanelFrame        = "Capture frame"
        PanelSnapshot     = "Snapshot to recordings folder"
        SnapshotRunning   = "Taking a snapshot of {0}..."
        SnapshotDone      = "Snapshot of {0} saved: {1}"
        SnapshotFailed    = "Snapshot of {0} failed: {1}"
        PanelEdit         = "Edit fields"
        PanelRemove       = "Remove"
        PanelDiag         = "DIAG page"
        PanelUiReset      = "Reset headset interface"
        PanelCompanion    = "Companion: attach / update"
        PanelAutoUpdate   = "Companion: auto-update on/off"
        PanelApprove      = "Companion: auto-approve"
        UiResetConfirm    = "Restart the Meta interface of {0}? The player drops to a loading screen. [Y/N]"
        UiResetDone       = "Headset interface of {0} restarted."
        UiResetFailed     = "Could not reset the interface of {0}: {1}"
        PanelReboot       = "Reboot headset"
        RebootConfirm     = "Reboot {0}? It restarts completely (about a minute). [Y/N]"
        RebootDone        = "Reboot sent to {0}."
        RebootFailed      = "Could not reboot {0}."
        PanelFooter       = "Press a key - 0 / Esc back to the main screen"
        RemoveConfirm     = "Remove {0} from the registry? [Y/N]"
        PanelWebDisabled  = "The web server is disabled - the DIAG page is not available."
        PanelGone         = "This headset is no longer in the registry."
        HelpTitle         = "KEYBOARD SHORTCUTS"
        HelpMain          = "MAIN SCREEN  (type, then Enter)"
        HelpQuick         = "QUICK COMMANDS  (headset ID first, then the action letter)"
        HelpPanel         = "HEADSET PANEL  (one key, no Enter)"
        HelpSub           = "SUB-MENUS"
        HelpSystem        = "SYSTEM  (main screen only)"
        HelpOpen          = "Open the headset panel"
        HelpKill          = "Kill its current capture"
        HelpStart         = "Start its capture now"
        HelpRec           = "Turn its recording on/off"
        HelpAuto          = "Turn its auto-cast on/off"
        HelpHelp          = "This help"
        HelpReload        = "Reload modules and configuration"
        HelpRefresh       = "Redraw the screen"
        HelpSubKeys       = "Press the key shown in front of an option - no Enter needed."
        HelpSubBack       = "0 or Esc goes back to the previous screen."
        HelpTextInput     = "Names, addresses, IDs in lists and values are typed and confirmed with Enter."
        HelpQuit          = "Quit the application"
        HelpRestart       = "Restart the application"
        HelpShutdown      = "Shut down this PC (asks YES, or REBOOT to restart it)"
        HelpWeb           = "WEB MONITOR ADDRESSES"
        HelpWebNone       = "The web server is disabled."
        HelpWebDefault    = "default route"
        HelpWebNoLink     = "Links are clickable in Windows Terminal; in this console window, copy the address instead."
        HelpLiveRefresh   ="The header and table refresh every {0} s while nothing is typed (Console.live_refresh_sec)."
        HeadsetsTitle     = "HEADSETS"
        HsScan            = "Scan the network"
        HsAddManual       = "Add manually"
        HsEdit            = "Edit a headset"
        HsRemove          = "Remove a headset"
        HsLaunchApp       = "Launch an app"
        HsWifiAdb         = "Enable WiFi ADB on a USB headset"
        HsSerial          = "Register / update by serial number (USB)"
        HsDiscovered      = "Discovered devices"
        HsCompanion       = "Install the VRHM Companion app (USB, recommended)"
        HsAutoEnable      = "Install the ADB auto-enable app (USB, secondary)"
        HsDiscoveredNone  = "No discovered device is waiting."
        ToggleHint        = "Type a headset ID + Enter to toggle it - Enter alone goes back."
        AutoCastTitle     = "AUTO-CAST"
        RecordingTitle    = "RECORDING"
        ServicesTitle     = "SERVICES"
        SvcWebRestart     = "Restart the web server"
        SvcWebStop        = "Stop the web server"
        SvcMtxRestart     = "Restart MediaMTX (with every capture)"
        SvcMtxStop        = "Stop MediaMTX"
        SvcRecast         = "Video recast URLs"
        SvcBenchmark      = "Stream benchmark"
        SvcFirewall       = "Firewall block rules"
        SvcStatusWeb      = "Web server"
        SvcStatusMtx      = "MediaMTX"
        ConfigTitle       = "CONFIGURATION"
        CfgWifi           = "WiFi networks"
        CfgAdbWifi        = "ADB WiFi modes"
        CfgShortcuts      = "Shortcuts (Desktop, Windows startup)"
        CfgCapture        = "Video capture mode"
        CfgQuality        = "Video quality automation"
        CaptureStreamOnly = "stream only"
        CaptureBoth       = "stream + local window"
        CaptureLocal      = "local window only"
        CaptureTitle      = "VIDEO CAPTURE MODE"
        CaptureCurrent    = "Current mode"
        CaptureOpt1       = "Stream only - no scrcpy window, lowest CPU, stream on the website"
        CaptureOpt2       = "Stream + local scrcpy window"
        CaptureOpt3       = "Local scrcpy window only - no stream, no web video"
        CaptureNote       = "Switching restarts every running capture in the new mode."
        CaptureLocalWarn  = "Only the local scrcpy windows will open: no video on the web pages or restream links."
        CaptureConfirm    = "Continue? [Y/N]"
        CaptureSet        = "Capture mode set to {0}."
        Cancelled         = "Cancelled."
        AdbWifiTitle      = "ADB WIFI MODES"
        FilesTitle        = "FILES & LOGS"
        FilesRec          = "Open the recordings folder"
        FilesLogs         = "Open the logs folder"
        FilesApp          = "Open the application folder"
        FilesConfig       = "Edit config.json"
        FilesExport       = "Export the headset registry (CSV)"
        FilesLogPick      = "Open a log file"
        FilesBundle       = "Create a support zip of the logs (last 2 days)"
        QualityTitle      = "VIDEO QUALITY AUTOMATION"
        BenchmarkTitle    = "STREAM BENCHMARK"
    }

    # Voice: push to talk groups, headset listen and PC microphone talk (voice manager + console CLI).
    Voice = @{
        Disabled            = 'Talk is disabled in the configuration.'
        GroupNameInvalid    = 'The group name must be 1 to 40 characters.'
        GroupColorInvalid   = 'The group colour must look like #3b82f6.'
        GroupExists         = 'A group with this name already exists.'
        GroupUnknown        = 'Unknown group.'
        OpNameEmpty         = 'A name is required.'
        OpNameTooLong       = 'A name has {0} characters at most.'
        OpNameBadChar       = 'A name cannot hold < > & " \ or control characters.'
        OpNameExists        = 'This name is already in the list.'
        OpNameUnknown       = 'This name is not in the list.'
        OpNameLast          = 'Keep at least one name.'
        TargetAll           = 'All headsets'
        NoTarget            = 'No headset with a known address in this target.'
        NoConnected         = 'No connected headset in this target.'
        NoHeadsetReached    = 'No headset answered.'
        CompanionNoVoice    = 'The VRHM Companion on this headset has no voice support: reinstall the Companion from the headset settings page.'
        IssueMissing        = 'No talk: the VRHM Companion app is not installed. Install it from the headset settings page.'
        IssueForeign        = 'No talk: the VRHM Companion app is attached to another VRHM server. Adopt the headset from its settings page.'
        IssueSilent         = 'No talk: the VRHM Companion app does not answer. Open it on the headset, or install it again from the headset settings page.'
        IssueOld            = 'VRHM Companion {0} is too old, {1} is needed. Update it from the headset settings page.'
        CliStateIssues      = 'Online headsets not ready for talk:'
        DeliveryTitle       = 'Who hears you'
        DeliveryHeard       = 'hears you'
        DeliverySilent      = 'receives silence'
        DeliveryWaiting     = 'waiting for audio'
        DeliveryError       = 'not receiving'
        DeliveryIdle        = 'not playing'
        DeliveryNoVoice     = 'Companion without voice'
        DeliveryUnreachable = 'no answer'
        DeliveryReduced     = '(near you, {0} dB)'
        DeliverySummary     = '{0}/{1} headsets hear you'
        FfmpegMissing       = 'ffmpeg.exe was not found.'
        SoundUnknown        = 'Unknown sound.'
        SoundTooBig         = 'The file must be between 64 bytes and 3 MB.'
        SoundFormat         = 'Not an audio file (MP3, WAV, OGG, FLAC or M4A).'
        Sound_station       = 'Station chime'
        Sound_twotone       = 'Two-tone'
        Sound_bell          = 'Soft bell'
        Sound_beep          = 'Radio beep'
        Sound_rise          = 'Rising (conference start)'
        Sound_horn          = 'Horn (announcement)'
        Sound_roger         = 'Roger beep (announcement end)'
        Sound_fall          = 'Falling (conference end)'
        ScrcpyMissing       = 'scrcpy.exe was not found.'
        NeedMediaMtx        = 'Streaming (MediaMTX) is disabled: enable it in the configuration to use Talk.'
        NeedStreamMode      = 'The capture mode is LocalWindow, which has no streaming server: switch to a streaming mode.'
        MediaMtxDown        = 'The streaming server (MediaMTX) does not answer.'
        DeviceInvalid       = 'Invalid audio device name.'
        HeadsetUnknown      = 'Unknown headset.'
        HeadsetNotReachable = 'The headset is not reachable over USB or WiFi ADB.'
        ListenNoAudio       = 'No audio came from the headset microphone (see the scrcpy log of {0}).'
        ListenPushFailed    = 'ffmpeg stopped right after it started (see {0}).'
        CliTile             = 'Talk'
        CliTitle            = 'VOICE / TALK'
        CliList             = 'List groups'
        CliCreate           = 'Create a group'
        CliRename           = 'Rename or recolour a group'
        CliDelete           = 'Delete a group'
        CliMembers          = 'Set the members of a group'
        CliListen           = 'Listen to a headset, a group or all (on/off)'
        CliTestTone         = 'Send a test tone'
        CliPcMic            = 'Talk from this PC microphone'
        CliState            = 'Show the state'
        CliHttps            = 'Tablet and phone access (HTTPS)'
        CliHttpsOff         = 'The HTTPS Talk page is off (PTT.https_enabled in the configuration).'
        CliHttpsDown        = 'The HTTPS Talk page is not running on port {0}. Restart the application and approve the firewall prompt; see the log for the reason.'
        CliHttpsOn          = 'The HTTPS Talk page is running on port {0}. On the tablet, open:'
        CliHttpsFingerprint = 'Certificate fingerprint (SHA-256), to compare on the tablet:'
        HttpsListening      = 'The web site is also served over HTTPS on port {0}.'
        HttpsFailed         = 'The web site cannot be served over HTTPS on port {0}: {1}'
        HttpsFirewallPending = 'the Windows firewall rule is not set up yet. Restart the application and approve the administrator prompt.'
        HttpsNewCa          = 'Talk over HTTPS: new local certificate authority created. Tablets that trusted the previous one must trust it again.'
        CliEnabled          = 'Talk for the whole application: {0} (off stops every communication)'
        CliStopAll          = 'Stop everything'
        CliStatus           = '{0} group(s), {1} talk session(s), {2} listen(s)'
        CliNoGroups         = 'No voice group yet.'
        CliPromptName       = 'Group name'
        CliPromptColor      = 'Colour #rrggbb (empty = default)'
        CliPromptGroupId    = 'Group id'
        CliPromptHeadsetIds = 'Headset ids separated by commas (empty = nobody)'
        CliPromptHeadsetId  = 'Headset id'
        CliPromptTarget     = 'Target: headset id, g<group id> or A for all headsets'
        CliPromptSeconds    = 'Duration in seconds (default {0})'
        CliPromptDevice     = 'Microphone number'
        CliBadInput         = 'Invalid input.'
        CliCreated          = 'Group created.'
        CliSaved            = 'Saved.'
        CliMovedFrom        = '{0} moved from {1} (a headset is in one team only).'
        CliDeleted          = 'Group deleted.'
        CliConfirmDelete    = 'Delete group ''{0}''? (Y/N)'
        CliListenStarting   = 'Starting the microphone capture (about 5 seconds)...'
        CliListenOn         = 'Listening to headset {0} on {1}.'
        CliListenOff        = 'Listening to headset {0} stopped.'
        CliToneSending      = 'Sending the test tone...'
        CliNoDevices        = 'No audio capture device found (is ffmpeg installed?).'
        CliTalking          = 'You are talking. Press any key to stop.'
        CliTalkEnded        = 'Talk ended.'
        CliStateTalks       = 'Talk sessions:'
        CliStateListens     = 'Listens:'
        CliStatePushes      = 'Operator audio on this PC:'
        CliStopped          = 'Everything stopped.'
        CliStoppedPartial   = 'Stopped, but some headsets did not answer.'
        ListenAlreadyStarting = 'Listening to this headset is already starting.'
        EmergencyStopped    = 'Stopped by an emergency stop.'
        ListenBridgeFailed  = 'The audio relay could not start.'
        RemoteOperatorRequired = 'An operator name is required.'
        CallGone            = 'This call was already ended.'
        TalkStopped         = 'The talk was stopped while it started.'
        PttOffHeadset       = 'Talk is off on this headset.'
        PttOffTarget        = 'Talk is off on every headset of this target.'
        CliOperators        = 'Operators: everyone or one group'
        CliNoOperators      = 'No operator yet: open the Talk page first.'
        CliScopeGlobal      = 'everyone'
        CliPromptOperator   = 'Operator number'
        CliPromptScope      = 'Group id, or 0 for everyone'
        OperatorUnknown     = 'Unknown operator.'
        NotAllowed          = 'Your profile does not allow this.'
        OutOfScope          = "{0} is limited to the group '{1}'."
        CliPttSwitch        = 'Talk on/off for a headset'
        CliMicSource        = 'Headset microphone source: {0}'
        CliMicSourceSet     = 'Headset microphone source is now: {0}. It applies to the next listen.'
        CliNear             = 'Lower the voice in a headset near the operator: {0}'
        CliReadyMics        = 'Players'' microphones kept ready (headset app 1.8+): {0}'
        CliAnnounceWait     = 'Announce: wait for the end of the sound before the voice: {0}'
        CliLevels           = 'Headset voice levels: speaker {0} %, mic {1} %'
        CliLevelsAll        = 'All headsets'
        CliLevelsWho        = 'Headset id, G + team id (G2), or 0 for all headsets'
        CliLevelsWhat       = 'S = speaker (0-100), M = mic (0-200), R = same as all headsets'
        CliLevelsValue      = 'Level in %'
        CliSounds           = 'Sounds: announcement, conference start and end'
        CliSoundsTitle      = 'VOICE SOUNDS'
        CliNames            = 'Random operator names (dice)'
        CliNamesTitle       = 'RANDOM OPERATOR NAMES'
        CliNamesCount       = '{0} names{1}'
        CliNamesBuiltIn     = 'built-in list'
        CliNamesList        = 'List the names'
        CliNamesAdd         = 'Add a name'
        CliNamesRemove      = 'Remove a name'
        CliNamesReset       = 'Restore the default names'
        CliNamesResetConfirm = 'Put the {0} default names back? Names you added are removed. (Y/N)'
        CliPromptOpName     = 'Name'
        CliSoundNone        = 'No sound'
        CliSoundChime       = 'Headset chime'
        CliNoSounds         = 'No uploaded sound yet.'
        CliPromptNumber     = 'Number'
        CliSoundAnnounce    = 'Announcement sound: {0}'
        CliSoundAnnounceEnd = 'Announcement end sound: {0}'
        CliSoundConfStart   = 'Conference start sound: {0}'
        CliSoundConfStop    = 'Conference end sound: {0}'
        CliSoundAdd         = 'Add a sound from a file (MP3, WAV, OGG, FLAC, M4A)'
        CliSoundDelete      = 'Delete an uploaded sound'
        CliSoundPlay        = 'Play a sound in headsets'
        CliPromptSoundFile  = 'Full path of the audio file'
        CliPromptSoundName  = 'Name (empty = file name)'
        CliSoundAdded       = 'Sound added: {0}'
        CliSoundPlayed      = 'Playing ({0} s).'
        ListenInConference  = 'This headset is in a conference: you hear it there.'
        CliAnnounce         = 'Announcement from this PC microphone (only you are heard)'
        CliConference       = 'Conference of a group or of everyone (on/off)'
        CliConferenceSet    = 'Conference: {0}'
        CliAnswerTail       = 'Walkie-talkie: the players stay heard {0} s after the release (0 = only while held)'
        CliPromptTail       = 'Seconds (0 to 60)'
        CliMaxSpeakers      = 'Voices at the same time in a conference: {0}'
        CliPromptMaxSpeakers = 'Number of voices (1 to 8)'
        CliPttSwitchLater   = 'saved, the headset gets it when it answers ({0})'
        Talk = @{
            OnAirSwitch         = 'On air'
            OnAirTip            = 'Turn off to leave your call and stop your talk and listens on this page (other operators go on)'
            OffAirDone          = 'Off air: your call, talk and listens on this page stopped.'
            PartOff             = 'Off air: turn On air back on to talk.'
            MySettings          = 'My settings'
            SettingsClose       = 'Close'
            TabCall             = 'Call'
            TabGroups           = 'Groups'
            TeamsTitle          = 'Teams'
            AllTeam             = 'All headsets'
            HeadsetsConnected   = 'Headsets (connected only)'
            NoHeadsetOnline     = 'No headset of this team is connected.'
            NConnected          = '{0} connected'
            ConfNone            = 'No conference running'
            ConfRunning         = 'Conference running'
            InCall              = 'In call {0}'
            ConfOnText          = 'Conference on: players hear each other'
            Join                = 'Join'
            Leave               = 'Leave'
            JoinHint            = 'Join to talk and announce'
            AnnounceTo          = "to {0}`n{1} connected"
            MuteMe              = 'Mute me'
            UnmuteMe            = 'Unmute me'
            HotkeyHint          = 'key: {0}'
            MuteHeadset         = 'Mute this headset for me'
            UnmuteHeadset       = 'Hear this headset again'
            MuteHeadsetConf     = 'In a conference: muting one headset needs a Companion update'
            HeadsetMutedTag     = 'muted'
            InCallTag           = 'in call'
            CallHeadset         = 'Call {0} alone'
            HangUpHeadset       = 'Hang up {0}'
            HoldHeadset         = 'Hold to talk to {0}'
            AnnouncingTitle     = '{0} is announcing'
            AnnouncingSub       = 'to {0} - {1}'
            AnnounceOverlayBody = 'Everything else is silent until the announcement ends. You can still use STOP ALL in the settings.'
            MyLevels            = 'My levels'
            MyVoiceLevel        = 'My voice in headsets'
            HearLevel           = 'I hear players at'
            SoundProcessing     = 'Sound processing'
            EchoRemover         = 'Echo remover'
            AutoGain            = 'Auto gain (players)'
            HotkeyLabel         = 'Hold-to-talk key'
            SetKey              = 'Set key'
            SetKeyWait          = 'Press a key...'
            AdminSettings       = 'Server talk settings (admin)'
            EmergencyStop       = 'Emergency stop all'
            StopConfirmTitle    = 'Stop all communications?'
            StopConfirmBody     = 'Every call, conference, announcement and listen stops, for every operator.'
            StopConfirmCheck    = 'I understand'
            Cancel              = 'Cancel'
            StopAllBtn          = 'Stop all'
            TeamLevels          = 'Team levels'
            TeamMenu            = 'Team menu'
            ChangeColor         = 'Change colour'
            CustomColor         = 'Custom colour'
            ColorHue            = 'Colour'
            ColorLight          = 'Light'
            ColorSet            = 'Set'
            RenameTeam          = 'Rename'
            NoOperator          = 'no operator'
            LevelSpeakerShort   = 'Speaker'
            LevelMicShort       = 'Mic'
            PttSettings         = 'PTT settings'
            ListenInConference  = 'In a conference: you hear this headset there.'
            Conference          = 'Conference'
            ConferenceTip       = 'Everybody here hears each other, hands-free. The microphone of a headset is sent while its player speaks.'
            ConferenceStarting  = 'Starting...'
            ConferenceIn        = '{0} of {1} headsets in'
            ConferenceEmpty     = 'No headset here.'
            ConferenceNoOnline  = 'On - waiting for a headset to come online.'
            ConferenceTalking   = 'Speaking: {0}'
            ConferenceWaiting   = 'Waits: the global conference is on.'
            ConferencePaused    = 'Paused by an announcement'
            ConferenceHear      = 'Hear it'
            ConferenceHearing   = 'Hearing'
            ConferenceOffline   = 'does not answer'
            ConferenceOld       = 'VRHM app too old (1.8.0 needed)'
            ConferenceOffState  = 'Talk off'
            ConferenceJoining   = 'joining'
            ConferenceError     = 'microphone muted on the headset'
            Announce            = 'ANNOUNCE'
            AnnounceHorn        = 'Chime...'
            AnnounceOn          = 'ANNOUNCING'
            AnnounceTip         = 'Only you are heard: conferences and the other operators are silent until you release.'
            AnnounceBanner      = 'ANNOUNCEMENT - {0} to {1}. Conferences and other operators are silent.'
            OperatorDice        = 'Another random name'
            PttOff              = 'Talk off'
            PttOffTitle         = 'Talk is off on this headset. Open its menu to turn it on.'
            PttOffGroup         = 'Talk is off on every headset of this group.'
            PttSwitch           = 'Talk on this headset'
            PttSwitchLater      = 'Saved. The headset gets it when it answers.'
            TrustRetry          = 'Try again'
            TrustNoServer       = 'The VRHM server does not answer.'
            TrustTitle          = 'Use this device as a walkie-talkie'
            TrustIntro          = 'The Talk page only works in HTTPS on this device: browsers allow the microphone there only.'
            TrustChecking       = 'Checking whether this device is ready...'
            TrustReady          = 'This device is ready. Opening the Talk page...'
            TrustQuickBody      = 'The browser shows a warning because the certificate comes from your own VRHM PC, not from a public company. Choose Advanced, then Proceed. It may ask again after some days.'
            TrustQuickButton    = 'Reload in HTTPS'
            TrustCaTitle        = 'Stop the warning on this device'
            TrustCaBody         = 'No more warnings on this device, also after the VRHM PC changes address.'
            TrustCaButton       = 'Download the certificate'
            TrustAndroid        = 'Android'
            TrustAndroid1       = 'Tap Download the certificate.'
            TrustAndroid2       = 'Open Settings and search for "CA certificate" (Security, Encryption and credentials, Install a certificate).'
            TrustAndroid3       = 'Choose CA certificate, Install anyway, and pick VRHM-Talk-CA.crt.'
            TrustAndroid4       = 'Come back to this page: the Talk page opens by itself.'
            TrustIos            = 'iPad and iPhone (Safari)'
            TrustIos1           = 'Tap Download the certificate and allow the profile.'
            TrustIos2           = 'Settings, General, VPN and Device Management: install the VRHM Talk CA profile.'
            TrustIos3           = 'Settings, General, About, Certificate Trust Settings: switch on VRHM Talk CA.'
            TrustIos4           = 'Come back to this page: the Talk page opens by itself.'
            TrustFingerprint    = 'Certificate fingerprint (SHA-256). It must match the one shown on the VRHM PC, console menu Voice, key H:'
            TrustLimits         = 'This certificate can only vouch for addresses of a private network, never for public web sites.'
            TrustOff            = 'The secure Talk page is not running on the VRHM PC. Restart VRHM on that PC and approve the firewall prompt, then reload this page.'
            PageTitle           = 'Talk'
            NoMicTitle          = 'The microphone is not available in this browser.'
            NoMicBody           = 'Browsers only allow the microphone on an HTTPS page or on localhost, and this page was opened over plain HTTP. You can still control groups, listen to players and use the buttons, but no voice is sent.'
            DisabledTitle       = 'Talk is disabled.'
            DisabledBody        = 'Enable it in the application configuration (Talk section).'
            NoMediaMtxTitle     = 'Streaming server not available.'
            NoMediaMtxBody      = 'MediaMTX is disabled in the configuration, so voice cannot be sent or received.'
            OperatorLabel       = 'Operator name'
            OperatorPath        = 'Voice path'
            OperatorPlaceholder = 'Your name'
            OperatorInvalid     = 'Enter a name (letters or digits).'
            OperatorNoLetters   = 'This name has no usable letter or digit: the voice path will be "operator".'
            MicLabel            = 'Microphone'
            MicTest             = 'Hold to test'
            MicOff              = 'Microphone off (opens when you talk)'
            MicConnecting       = 'Connecting...'
            MicLive             = 'Microphone on'
            MicReady            = 'Ready on {0} headset(s) - nothing is sent until you press'
            MicRetry            = 'Reconnecting (try {0})...'
            MicError            = 'Microphone error'
            MicDenied           = 'Microphone access was refused. Allow it in the browser address bar and try again.'
            MicNotFound         = 'No microphone was found on this device.'
            MicFailed           = 'The microphone could not be started: {0}'
            MicEnded            = 'The microphone was disconnected.'
            NeedName            = 'Enter your operator name first.'
            OptionsLabel        = 'Options'
            CallModeLabel       = 'Call mode'
            ModeWalkie          = 'Walkie-talkie'
            ModeWalkieHint      = 'Hold to talk'
            ModePhone           = 'Phone call'
            ModePhoneHint       = 'Click to open, both ways'
            HalfDuplexLabel     = 'Mute Listen while an operator talks (only needed when you still hear an echo)'
            LoopWarn            = 'Audio loop: your microphone hears the headset. Your voice is lowered to stop the squeal. Move the microphone away from the headset.'
            ListenLoop          = 'Audio loop between your speakers and the headset: Listen is lowered. Turn the speakers down or use earphones.'
            OperatorInUse       = 'Another device is using the name {0} now.'
            StopAll             = 'STOP ALL'
            StopAllDone         = 'Everything stopped.'
            StopAllPartial      = 'Stopped, but some headsets did not answer.'
            StatusNobody        = 'Nobody is talking.'
            StatusTalking       = '{0} talks to {1}'
            StatusYouTalking    = 'You are talking to {0}'
            StatusListening     = 'Listening: {0}'
            StatusServerDown    = 'Server unreachable'
            TargetAll           = 'All headsets'
            PttAll              = 'Talk to ALL headsets'
            ListenAll           = 'Listen to ALL headsets'
            ListenGroup         = 'Listen to {0}'
            ListenTargetOn      = 'Stop listening ({0})'
            ListenNobody        = 'No headset to listen to: {0}'
            ListenSkipped       = 'Not listening to: {0}'
            ListenSkipOff       = 'Talk off'
            ListenSkipOffline   = 'offline'
            OperatorsTitle      = 'Operators'
            OperatorDrag        = 'Drag it to the global section or to a group (or press Left / Right)'
            OperatorsNone       = 'No operator here: drag one.'
            GlobalTitle         = 'Global'
            ScopeEveryone       = 'Everyone'
            ScopeYou            = 'you'
            ScopeChanged        = 'You now talk to and hear: {0}'
            PttAllOn            = 'TALKING to ALL headsets'
            PttGroup            = 'Talk to {0}'
            PttGroupOn          = 'TALKING to {0}'
            PttHeadset          = 'Talk'
            PttHearing          = 'Listening'
            PttHearingTip       = 'You hear the player. It stops by itself a few seconds after the last word. Press to talk again.'
            PttNoAnswer         = 'You cannot hear this player: {0}'
            PttToggleHide       = 'Hide the talk buttons'
            PttToggleShow       = 'Show the talk buttons'
            PttButtonHold       = 'Hold to talk to this headset'
            PttButtonCall       = 'Call this headset: you hear each other until you hang up'
            PttButtonHangUp     = 'End the call'
            PttCall             = 'Call'
            PttCallTo           = 'Call {0}'
            PttCallAll          = 'Call ALL headsets'
            PttCalling          = 'Calling...'
            PttHangUp           = 'Hang up'
            CallEnded           = 'The call was ended.'
            JoinCall            = 'Join call'
            InCallWith          = 'In call: {0}'
            InCallWithTip       = 'This headset is in your call with {0}. Press to leave that call.'
            LeaveCall           = 'Leave call'
            JoinCallTip         = 'Talk to this headset only and hear it at once.'
            JoinGroup           = 'Join {0}'
            LeaveGroup          = 'Leave {0}'
            JoinAll             = 'Join all'
            LeaveAll            = 'Leave all'
            JoinConference      = 'Join the conference'
            LeaveConference     = 'Leave the conference'
            JoinPlace           = 'Join {0}'
            LeavePlace          = 'Leave {0}'
            JoinTip             = 'Hear the players at once. Phone call: your microphone is open unless muted. Walkie-talkie: hold to talk.'
            Mute                = 'Mute'
            Muted               = 'Muted'
            MuteTip             = 'Muted: you only listen. Tap again to talk.'
            LevelsTitle         = 'Headset voice levels'
            LevelSpeaker        = 'Headset speaker'
            LevelMic            = 'Headset mic'
            LevelSpeakerTip     = 'How loud your voice plays in the headsets: never quieter than this share of the headset volume, even when the player turned the sound down.'
            LevelMicTip         = 'How loud you hear the players (100 % = as received).'
            LevelsCustom        = 'Customize per headset'
            LevelsCustomOn      = 'Hide per headset levels'
            LevelReset          = 'Same as all'
            LevelResetTip       = 'This headset follows the global levels again.'
            LevelOwn            = 'Own levels'
            LevelFailed         = 'The level was not saved: {0}'
            HoldToTalk          = 'Hold to talk'
            HoldTalking         = 'Talking...'
            HoldToTalkTip       = 'Your microphone is open while held. You keep hearing the players.'
            ConfStart           = 'Start conference'
            ConfStop            = 'Stop conference'
            ConferenceOffText   = 'Conference off'
            JoinedNoConference  = 'players do not hear each other'
            JoinedYou           = 'You are in'
            ConfStoppedLeft     = 'The conference was stopped: you left it.'
            ScopeBanner         = 'You are in {0}: only the headsets of {0} are shown.'
            ScopeBackGlobal     = 'Back to Global'
            ShowOfflineLabel    = 'Show offline headsets'
            HeadsetOfflineTitle = 'Offline: the headset is not connected'
            AnnounceSound       = 'Announcement sound... talk after it'
            PttHeadsetOn        = 'TALKING'
            PttEmptyGroup       = 'This group has no headset.'
            GroupsTitle         = 'Teams'
            NewGroup            = '+ Team'
            NewGroupName        = 'Team {0}'
            PoolTitle           = 'Unassigned'
            PoolEmpty           = 'Every headset is in a group.'
            BlockEmpty          = 'Drop headsets here.'
            NoHeadsets          = 'No headset is registered yet.'
            Rename              = 'Click to rename'
            Recolor             = 'Group colour'
            DeleteGroup         = 'Delete team'
            ConfirmDelete       = 'Delete the team "{0}"? The headsets stay registered.'
            GripTitle           = 'Drag to move it to another team (a headset is in one team only). Drop on Unassigned to take it out of its team.'
            TileMenu            = 'Groups of this headset'
            TileMenuTitle       = 'Team'
            Listen              = 'Listen'
            ListenStarting      = 'Starting...'
            ListenOn            = 'Listening'
            ListenRemote        = 'Hear here'
            ListenTap           = 'Tap to play'
            ListenFailed        = 'Could not listen to {0}: {1}'
            ListenLost          = 'The audio of {0} stopped.'
            MicPathApp          = 'Sound sent by the VRHM app of the headset'
            MicPathScrcpy       = 'Sound captured by scrcpy (longer delay)'
            TalkFailed          = 'Talk failed: {0}'
            TalkPartial         = 'Not reached: {0}'
            MicDeviceLabel      = 'Microphone device'
            MicDeviceDefault    = 'Default microphone'
            MicLevel            = 'Microphone level'
            OnAir               = 'ON AIR'
            MicSilentWarn       = 'No sound from your microphone: check that it is not muted and that the right device is selected.'
            HeardYes            = 'Hears you'
            HeardSilent         = 'Receives silence'
            HeardWaiting        = 'Waiting for audio'
            HeardNo             = 'Not receiving'
            HeardNoVoice        = 'Companion too old'
            HeardSummary        = '{0}/{1} headsets hear you'
            HeardReduced        = 'Near you: {0} dB'
            HeardReducedTip     = 'This headset is close to you. It plays your voice more quietly to prevent a sound loop.'
            ListenNear          = 'Near you: quiet'
            ListenNearTap       = 'Press once for full volume, once more to stop.'
            ListenNearTip       = 'This headset hears the PC speakers: it is next to you. Its sound is turned down here so you do not hear everything twice.'
            Disabled            = 'Talk is disabled in the configuration.'
            ServerError         = 'Server error.'
            Saved               = 'Saved.'
            ErrGeneric          = 'The request failed.'
            Help                = 'Choose a team, then Join to hear its players at once. Phone call mode: your microphone stays open while you are in; Mute me to only listen. Walkie-talkie mode: hold Hold to talk (or the {0} key) to talk. Start conference lets the players of the team hear each other. Announce (once joined): the players hear only you. In Groups, drag a headset or an operator to another team (a headset is in one team only); drop a headset on Unassigned to take it out of its team.'
            OnlineYes           = 'online'
            OnlineNo            = 'offline'
            RemoteReleased = 'Remote talk released automatically (no key release received).'
            RemoteDuplicate = 'Another Talk page uses this operator name. Only the oldest one answers the Stream Deck: use one page per operator name.'
        }
    }
    Firewall = @{
        BannerTitle         = 'Windows Firewall is blocking VR Headset Manager ({0} rule(s))'
        BannerWhy           = 'A firewall Block rule overrides every Allow rule, so the headsets cannot reach this PC (Talk, restreaming, ADB over WiFi). Windows creates it when Cancel is chosen in its firewall popup.'
        ImpactMediaMtx      = 'Headsets cannot reach MediaMTX: Talk and restreaming fail.'
        ImpactAdb           = 'ADB over WiFi cannot connect to the headsets.'
        ImpactTools         = 'Video capture tools cannot receive data from the headsets.'
        ImpactHost          = 'The PowerShell host is blocked: the web server and companion discovery cannot be reached.'
        ImpactInstall       = 'A program of this installation is blocked from receiving connections.'
        ImpactPortWeb       = 'The web interface cannot be opened from other devices.'
        ImpactPortTalk      = 'Tablets and phones cannot open the HTTPS Talk page: no microphone for Talk.'
        ImpactPortMediaMtx  = 'Headsets cannot reach MediaMTX: Talk and restreaming fail.'
        ImpactPortCompanion = 'Companion discovery replies are blocked.'
        FixCommandIntro     = 'Open PowerShell as administrator and run:'
        NeedsAdmin          = 'This process is not running as administrator, so it cannot remove the rules itself.'
        FixButton           = 'Remove these rules'
        FixConfirm          = 'Remove {0} blocking firewall rule(s)? Only the rules listed here are deleted.'
        CopyButton          = 'Copy command'
        Copied              = 'Copied'
        Removed             = '{0} rule(s) removed.'
        NothingToRemove     = 'No blocking rule to remove.'
        RemoveFailed        = 'Some rules could not be removed.'
        InfoManual          = 'Blocking rule on {0}, set by an administrator - review manually (VRHM does not remove it).'
        PortDataIncomplete  = 'Some port rules could not be read without administrator rights: this list may be incomplete.'
        TaskTitle           = 'REMOVE BLOCKING FIREWALL RULES'
        TaskDetails         = 'Deleting these inbound Block rules (they override every Allow rule):'
        TaskAction          = 'Remove rules'
        CliTitle            = 'FIREWALL BLOCK RULES'
        CliNone             = 'No blocking firewall rule found for this installation.'
        CliIntro            = 'These Block rules override the Allow rules of VR Headset Manager:'
        CliOthers           = 'Other VRHM-looking programs also blocked (other copies, not removed here): {0}'
        CliRemoveKey        = 'Remove these rules'
        CliConfirmRemove    = 'Remove {0} blocking rule(s)? An administrator window may open. (Y/N)'
        CliRemoved          = '{0} rule(s) removed.'
        CliRemoveFailed     = 'Some rules are still present. As administrator, run: {0}'
        CliDeclined         = 'Nothing was removed (declined or cancelled).'
        CliCheckFailed      = 'The firewall could not be read: {0}'
        CliCockpit          = 'FIREWALL blocks {0} rule(s): {1} - Services menu, key F'
    }
    Power = @{
        Tile                 = 'Power (all)'
        Title                = 'POWER - ALL DEVICES'
        Counts               = 'Headsets: {0}   Kiosk screens: {1}'
        RestartHeadsets      = 'Restart all headsets'
        ShutdownHeadsets     = 'Shut down all headsets'
        RestartKiosks        = 'Restart all kiosk screens'
        ShutdownKiosks       = 'Shut down all kiosk screens'
        RestartDevices       = 'Restart all headsets and kiosk screens'
        ShutdownDevices      = 'Shut down all headsets and kiosk screens'
        ShutdownEverything   = 'Shut down everything: headsets, kiosks, this app and this PC'
        Confirm              = '{0}? (Y/N)'
        ConfirmEverything    = 'Type YES to shut down every headset, every kiosk screen, the app and this PC'
        CountsNoKiosk             = 'Headsets: {0}'
        ShutdownEverythingNoKiosk = 'Shut down everything: headsets, this app and this PC'
        ConfirmEverythingNoKiosk  = 'Type YES to shut down every headset, the app and this PC'
        ResultOk             = 'order sent'
        ResultFailed         = 'FAILED: {0}'
        NothingToDo          = 'No device registered for this order.'
        HostRestartScheduled = 'Host computer restart scheduled in {0}s'
    }
}
