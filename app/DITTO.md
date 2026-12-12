# Live leader test in the full app

The main CrowdHops frontend runs normally. Its map, radar, chat, and SOS
screens still use `MockMeshService`. The **Lider** line in the top bar reads
real Ditto Presence connections. Tap it for the live candidate list.

On a Mac with Flutter and Xcode:

1. Run `flutter pub get`, `flutter analyze`, and `flutter test` in `app/`.
2. Open `ios/Runner.xcworkspace` and choose your signing team. Enable Developer
   Mode and Trust on each iPhone.
3. Use one Ditto database and the same `LEADER_TEST_ID` on all phones. Set a
   unique label per phone:

```sh
cd app
export DITTO_ENV_FILE=/absolute/path/to/ditto.env
export LEADER_TEST_ID=field-test-1
LEADER_TEST_LABEL=P1 ./run-device.sh <iphone-id>
```

Run the last command in another terminal for each additional iPhone, changing
the label and device ID. `flutter devices` prints IDs. The environment file
needs `DITTO_DATABASE_ID`, `DITTO_DEVELOPMENT_TOKEN`, and `DITTO_SERVER_URL`.
Keep it outside git. The development token is compiled into this test build.

Launch once with internet to authenticate. Then put the iPhones in airplane
mode, turn Bluetooth and Wi-Fi back on, and leave Wi-Fi disconnected from any
network. Keep the app open. Set the battery slider in the leader panel to the
percentage shown by iOS. As phones join and leave, the list and leader update.

The election runs within the connected component visible to each phone. A
separated group can have its own leader. The order is: number of other phone
pairs that lose a route if the candidate leaves, direct links, battery, then
peer ID. Ditto Presence tests connectivity, not message delivery; run T5 and
T7 in `docs/TESTE.md` before claiming the mesh relays positions.
