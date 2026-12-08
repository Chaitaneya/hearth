<p align="center">
  <img src="docs/icon.png" width="120" alt="Hearth app icon">
</p>

<h1 align="center">Hearth</h1>

<p align="center">
  <b>A cozy pixel-art fireplace, Christmas tree and cat that live on top of your Mac.</b><br>
  Close your lid at night, and Santa visits while it sleeps.
</p>

<p align="center">
  <img src="docs/scene.png" alt="The fireplace, the cat in a Santa hat, and the Christmas tree with gifts">
</p>

---

## What it is

Hearth is a tiny native macOS app (Swift + AppKit + Core Animation, no Electron) that puts a
little cozy corner on your desktop:

- **A crackling fireplace** with stockings, a garland mantel and pixel flames.
- **A cat in a Santa hat** (Ginger, Midnight, Smoke or Snow) that follows the fire wherever you drag it,
  then curls up and naps. Bother her too much and she gets grumpy.
- **Snow you can play with.** Flakes drift over your screen, swirl away from your cursor and settle along
  the bottom. Roll snowballs, stack them into snowmen and dress them up.
- **A Christmas tree** with twinkling lights, baubles and a glowing star.
- **Gifts that appear while your Mac sleeps.** Close the lid, wake it up, and Santa's sleigh flies
  across the top of your screen and drops presents under the tree.
- **Every gift is a wish from a person**: their first name, their city and what they're wishing for
  this season. Gifts from strangers stay anonymous. Gifts from your **circle** (friends or a team) also
  show their X / Instagram handle so you can say hi. Open one and you get a card you can copy or save as
  a share-ready image.

It floats above your apps (or sits on the desktop only, your choice) and stays out of full-screen apps.
Clicks pass straight through everywhere except the fireplace, the cat, the tree and the gifts.

## Things to try

| You do | Hearth does |
| --- | --- |
| **Drag the fireplace** | The cat wakes up, watches, then walks (or runs, if it's far) over to the fire and settles down |
| **Click the fire, again and again** | It roars higher with every click. By the 3rd click the flames lick out of the arch and sparks jump onto the floor. At full blaze the cat jumps with a "!" |
| **Click the cat, again and again** | Happy eyes → waves a paw → stands up with both paws raised → grabby paws |
| **Click the tree, again and again** | Shakes harder each time, the star spins, snow falls off the branches. At max, the tree hops and bursts confetti |
| **Pick up the cat** | It dangles, then walks back to the fire when you let go |
| **Sleep your Mac for a minute or more** | After you unlock, Santa flies over and drops a gift (two after 5+ hours of sleep) |
| **Click a gift** | The lid pops off with confetti, and a card shows who it's from and their wish (plus "say hi" links if it's from your circle) |
| **Drag through the snow by the fire** | A snowball rolls along, growing as it picks up snow and leaving a bare trail |
| **Roll one snowball into another** | The smaller one pops on top. Two or three balls make a snowman (with coal eyes and a carrot nose) |
| **Click a snowman** | Its wardrobe opens: scarf, hats, mittens and more. You earn a new piece for every 15 minutes Hearth runs |
| **Build a snowman next to the fire** | It sweats, then melts into a puddle |
| **Keep dragging the cat around** | She gets grumpy (💢), hisses instead of purring, and if you push it she knocks your snowman over |

Everything calms back down on its own a few seconds after you stop clicking.

<p align="center">
  <img src="docs/cat.png" width="49%" alt="The cat's poses: sitting, waving, paws up, sleepy, sleeping, walking">
  <img src="docs/blaze.png" width="49%" alt="The fireplace at full blaze, flames spilling out of the arch">
</p>

## Gifts

<p align="center">
  <img src="docs/card-sender.png" width="44%" alt="A gift card from a person, showing their wish and social handles">
  <img src="docs/share-sender.png" width="40%" alt="The 1080×1350 share image">
</p>

- **Common gifts** come wrapped in all sorts of paper. Each one is a wish from a person.
- **Strangers stay anonymous, friends get identity.** Gifts from The Big Fire (the public pool) show only
  a first name, a city and the wish: no handles, no links. Handles and "say hi" appear only on gifts from
  your own circle. This is deliberate: handles typed into a form can't be verified, and anonymous wishes
  leave nothing worth spamming, impersonating or scraping.
- **Rare golden gifts** glow and sparkle.
- **Legendary gifts** are a letter from Santa himself, mentioning how long you slept.
- **Copy card / Save image** renders a 1080×1350 portrait image (Instagram-ready) with the wish on it
  (and the sender's handle, for circle gifts). Saved images go to `~/Pictures/Hearth`.

> **Status:** the backend that collects real people's wishes isn't built yet, so gifts currently
> come from **10 built-in demo senders**, marked "DEMO SENDER". When the backend lands, it drops real
> entries into `~/Library/Application Support/Hearth/pool.json`. The app strips handles from any entry
> that isn't from a circle, even if the file contains them. The full v1 plan is in
> [docs/v1-plan.md](docs/v1-plan.md).

## Install & run

Requirements: a Mac with Apple silicon (M1 or newer) and macOS 14 or later.

### One-line install (recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/Chaitaneya/hearth/main/scripts/install.sh | bash
```

This downloads the latest `Hearth.app` from GitHub Releases into `/Applications` (or `~/Applications`)
and opens it. It's a short script; [read it first](scripts/install.sh) if you like. Hearth isn't
notarized by Apple (it's a free, independent project), and installing with `curl` avoids the
"can't verify the developer" prompt you'd get from a browser download.

### Downloading it in a browser instead

Grab `Hearth.zip` from the [latest release](https://github.com/Chaitaneya/hearth/releases/latest),
unzip it and move `Hearth.app` to Applications. The first time you open it, macOS will warn that it
can't verify the developer. Open **System Settings → Privacy & Security**, scroll down, and click
**Open Anyway** next to the Hearth message. You only need to do this once.

### Building from source

Needs Swift 5.9+ (Xcode or just the Command Line Tools).

```bash
git clone https://github.com/Chaitaneya/hearth.git
cd hearth
./build.sh
open Hearth.app
```

`build.sh` compiles a release build, generates the app icon from the pixel art, writes the
`Info.plist`, and ad-hoc signs `Hearth.app`. Apps you build yourself open without any warning.

To publish a new version, run `scripts/release.sh` and upload `dist/Hearth.zip` to a new GitHub
Release, keeping the asset name exactly `Hearth.zip`.

To use **Launch at Login**, keep `Hearth.app` in your Applications folder.

### Turning it off

Hearth has no Dock icon. Look for the **fireplace icon in the menu bar** (top-right of your screen):

- **Hide Hearth**: tuck everything away until you choose Show again
- **Turn Off for Today**: hide until 6 am tomorrow
- **Quit Hearth**: close the app completely

The same menu has **Send Santa Now** (see a gift drop without sleeping your Mac), **Call the Cat**,
**Bring Everything Back Here**, **Float Above Apps**, **Calm Mode** and **Launch at Login**, plus:

- **Snow**: Always, Now and Then (a 6-minute shower every 20 minutes, the default) or Off. Off hides all
  snow and snowmen and catches no clicks. Also: dress the snowman, see your next decoration, clear the snow.
- **Cat**: pick her coat (Ginger, Midnight, Smoke, Snow) and see her mood.
- **Size**: Small or Medium for everything.

## Performance

Hearth is built to be invisible to your battery and frame rate:

- **No per-frame app code while idle.** Every ambient animation (fire, lights, breathing, blinking,
  tail swish, zzz) is a Core Animation animation that runs in the system render server. Hearth's own
  CPU sits at about **0%**.
- **Pixel art is tiny.** Sprites are drawn on small grids (the cat is 40×40 pixels) and scaled up with
  nearest-neighbour filtering, so textures take kilobytes, not megabytes. Memory is about **22–25 MB**.
- **Low frame rates by design.** The fire is a 12-frame flipbook at 10 fps, and every ambient
  animation requests 15–24 fps, so the window server isn't redrawing these windows at 120 Hz.
  Measured with the Mac idle: **WindowServer ~0.5% total** with Hearth running.
- **Big effects only exist while you play.** The tall flames, escaping sparks and snow are created
  on click and removed when things calm down.
- **Click-through is event-driven.** Whether a window catches the mouse is decided per mouse-move
  event (no polling), and animations pause when the display sleeps or the windows are covered.
- **Snow is light.** Flakes are 64 tiny layers moved only when they cross a pixel, at 12 fps: Hearth's
  CPU stays around 1% and the window server about 2–5% while it snows, and nothing at all with snow Off.
  Snow near your apps never takes their clicks.
- **Silent.** No sound effects.

## How it's built

```
Sources/Hearth/
  Pixel.swift            tiny pixel-art engine: masks, auto 1-px outlines, edge shading, CGImage output
  ArtCat.swift           the cat (all poses + Santa hat), drawn on a 40×40 grid
  ArtFireplace.swift     fireplace, logs, pixel flame + flare flipbooks, soft glows
  ArtTree.swift          tree, baubles, lights, star, and the gift box generator
  ArtSleigh.swift        Santa, sleigh and reindeer (two gallop frames)
  ArtCore.swift          drawing helpers, layer helpers, frame-rate caps
  FireplaceController    fire window: flipbook, stoking/heat levels, sparks
  TreeController         tree window: lights, jolly levels, snow, gift drop + open animations
  CatController          cat window: walking, sitting, sleeping, petting levels, startle
  Santa.swift            sleigh flyover + sleep/wake watcher (waits for unlock)
  Senders.swift          the people gifts come from (local pool / demo senders)
  QuoteCard.swift        the gift card (person card + Santa note card)
  ShareCard.swift        the 1080×1350 share image
  Quotes.swift           Santa's notes and letters (shuffle bag, no repeats)
  Snow.swift             falling snow, the snowy ground, rolling/stacking snowmen, melting (+ `--snowtest`)
  Decorations.swift      snowman decorations, the wardrobe panel, toasts
  Sprites.swift          exports the art for the website (`--sprites`)
  Windows.swift          click-through floating panels, mouse routing, size scaling, full-screen effects
  AppDelegate.swift      menu bar, layout, persistence wiring
  Store.swift            UserDefaults-backed state
```

The website and its API live in `web/` (one free Cloudflare Worker), the database in `supabase/`.

Every asset is generated in code, so there are no image files to ship. To see them all:

```bash
swift build -c release
.build/release/Hearth --previews ~/Desktop/hearth-previews
```

## Roadmap

- [x] **Website**: a pixel 3D world you scroll through, with Google sign-in (`web/`).
- [x] **Backend** (Supabase + a Cloudflare Worker): locked-down tables, sign-in checks, tests.
- [x] **Snow, snowmen, decorations, cat coats and moods, Small / Medium size.**
- [x] **Secret Santa circles**: start one or join with a link (friends, teams, companies). The sleigh
      draws names, missions arrive on your Mac (Connect my Mac) or on the website, and on exchange day
      a gold gift shows who your own Santa was.
- [x] **Notes**: your Santa writes one short note a day; it arrives the next morning as a sealed envelope,
      postmarked from the North Pole. No replies, so the Santa stays a secret. "I have their gift" lets the organizer
      see how many gifts are ready.
- [ ] **The Big Fire**: anyone without a circle joins one public circle and swaps wishes with
      strangers around the world.

---

<p align="center"><sub>Made with warmth. Stay cozy. 🔥🐈🎄</sub></p>
