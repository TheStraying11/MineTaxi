# MineTaxi

MineTaxi dispatches PneumaticCraft drones to pick up Minecraft players and carry them to a destination. The scrollable dropdown receives the full online list reported by the station's Player Detector over Rednet.

## Install

MineTaxi uses CC:Tweaked, Advanced Peripherals, and PneumaticCraft: Repressurized. Enable the CC:Tweaked HTTP API for installation. Use an Advanced Computer or Advanced Pocket Computer for the clickable client.

Run `id` on both computers and keep their IDs handy.

On the station computer, run the [host installer](install-host.lua).

```sh
wget run https://raw.githubusercontent.com/TheStraying11/MineTaxi/main/install-host.lua
```

On the other computer, run the [client installer](install-client.lua).

```sh
wget run https://raw.githubusercontent.com/TheStraying11/MineTaxi/main/install-client.lua
```

On each computer, enter the other computer's ID, the same Minecraft username, and the same shared password. Setup derives a key with PBKDF2-HMAC-SHA-256 using that username in lowercase as the salt. The key stays on the paired computers. MineTaxi uses ccCrypt and authenticates messages between the pair.

The installers create their own entries in `/startup`. The host opens a listener tab on computers with multishell. On a standard computer, run `minetaxi-host serve`. Run `minetaxi status` on the client to check the connection. When replacing an existing station program, stop that program before starting MineTaxi so one listener controls the dispenser.

## Drone station

Place a wireless modem on the **back**, a dispenser on the **top**, and a Drone Interface on the **right** of the host computer. Connect a Player Detector and an Environment Detector, either directly or over the wired peripheral network. The Drone Interface must support the `teleport` and `suicide` actions. The latter turns the drone back into an item at the station.

In the PneumaticCraft Programmer, open the import menu and paste the JSON below from your clipboard. Write the program to a charged drone, then load it into the dispenser. The two Coordinate Operator widgets calculate `P1` and `P2` from `$drone_pos` using offsets of `[3, 3, 3]` and `[-3, -3, -3]`. Keep the Drone Interface inside that box around the launch position so the Computer Control widget can find it. The program uses those variables for the area at runtime.

```json
{
  "version": 3,
  "widgets": [
    {
      "pos": {
        "x": 53,
        "y": 61
      },
      "type": "pneumaticcraft:start"
    },
    {
      "pos": {
        "x": 53,
        "y": 94
      },
      "inv": {},
      "type": "pneumaticcraft:computer_control"
    },
    {
      "area_type": {
        "type": "pneumaticcraft:box"
      },
      "var1": "P1",
      "var2": "P2",
      "pos": {
        "x": 68,
        "y": 94
      },
      "pos1": [
        -272,
        64,
        4359
      ],
      "pos2": [
        -274,
        62,
        4357
      ],
      "type": "pneumaticcraft:area"
    },
    {
      "pos": {
        "x": 53,
        "y": 72
      },
      "var": "P1",
      "type": "pneumaticcraft:coordinate_operator"
    },
    {
      "pos": {
        "x": 53,
        "y": 83
      },
      "var": "P2",
      "type": "pneumaticcraft:coordinate_operator"
    },
    {
      "pos": {
        "x": 38,
        "y": 72
      },
      "var": "$drone_pos",
      "using_var": true,
      "type": "pneumaticcraft:coordinate"
    },
    {
      "pos": {
        "x": 38,
        "y": 83
      },
      "var": "$drone_pos",
      "using_var": true,
      "type": "pneumaticcraft:coordinate"
    },
    {
      "pos": {
        "x": 68,
        "y": 72
      },
      "coord": [
        3,
        3,
        3
      ],
      "type": "pneumaticcraft:coordinate"
    },
    {
      "pos": {
        "x": 68,
        "y": 83
      },
      "coord": [
        -3,
        -3,
        -3
      ],
      "type": "pneumaticcraft:coordinate"
    }
  ]
}
```

The host gives each drone the **MineTaxi** nametag as it connects. After drop-off, the host returns the drone to its recorded launch block and turns it back into an item. Place an Absorption Hopper in range and route the item back to the dispenser. Run `minetaxi-host home X Y Z` to set a different return block. For repeated trips, route the drone through a charger as needed.

## Request a ride

Run `minetaxi`, then open the player dropdown and select a player.

| Button | Rider | Destination |
| --- | --- | --- |
| **Request ride** | Selected player | Entered X, Y, Z coordinates |
| **Teleport to me** | Selected player | The account used during setup |
| **Teleport to them** | The account used during setup | Selected player |

For a roster across dimensions, Advanced Peripherals requires multidimensional player detection and an unlimited detector range. MineTaxi checks the relevant players' dimensions before dispensing. The drone flies for pickup, drop-off, and return legs shorter than 30 blocks, measured in a straight line. For legs of 30 blocks or more, it teleports directly from the leg's starting point. The drone uses local movement to mount the rider. Each jump costs 10,000 mL of compressed air, so budget up to 30,000 mL for a trip with three jumps. Keep target blocks clear and their chunks loaded. MineTaxi verifies arrival before running the drone's passenger export. The drone waits for export to finish before returning. If a leg fails, MineTaxi reports it and attempts to return the drone home using the same distance rule.

If a drone stays connected after an interrupted trip, `minetaxi-host recover` tries to return it. After you recover a disconnected drone manually, use `minetaxi-host reset confirmed` to clear the station for another launch.

## License

MineTaxi is available under the [MIT License](LICENSE). The installers bundle Anavrins' [SHA-256](https://pastebin.com/6UV4qfNF) and [ChaCha20](https://pastebin.com/GPzf9JSa) modules with their [MIT notice](vendor/LICENSE). They fetch pinned versions of [ccCrypt](https://github.com/TheStraying11/ccCrypt), [Obsi](https://github.com/simadude/obsi2), and [simpleConcepts](https://github.com/TheStraying11/simpleConcepts) as needed.

After editing `src/`, run `python3 scripts/build_installers.py` to regenerate the two installer files.
