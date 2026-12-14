OpenHaptic Bridge GET /v1/devices bodies (fake ids, serials and MACs), used by the Kotlin
OhbAccessoriesTest. Not a shell probe: the Companion reads the loopback API directly.
synthetic_untested_devices.json: devices not tested on hardware yet (bHaptics Tactosy for hands/feet/arms,
Tactal reported as type "face", OWO reported as type "jacket" with no battery: its SDK only gives a link state).
