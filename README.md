<p align="center">
  <a href="https://youtu.be/PFCfjnZFKjw"><img src="docs/trailer.jpg" width="820" alt="Watch the two-minute trailer: Santa's sleigh flies over a pixel-art fireplace, a cat in a Santa hat and a Christmas tree"></a>
</p>

<h1 align="center">Hearth</h1>

<p align="center">
  <b>Free Secret Santa for teams, delivered by sleigh.</b><br>
  It comes with a pixel-art fireplace, a Christmas tree and a cat that live on your Mac.
</p>

<p align="center">
  🎁 Three companies ran their 2026 Secret Santa on Hearth.
</p>

<p align="center">
  <a href="https://santa.hearth-christmas.workers.dev"><b>Start a Secret Santa</b></a> ·
  <a href="#install-the-mac-app"><b>Get the Mac app</b></a> ·
  <a href="https://youtu.be/PFCfjnZFKjw"><b>Watch the trailer</b></a>
</p>

---

Hearth has two parts, and each works without the other:

- **The website** runs your team's Secret Santa. It works on any phone or computer.
- **The Mac app** puts a small Christmas scene on your desktop. Connect it to your circle, and Santa's sleigh
  brings your Secret Santa missions to your screen.

## Secret Santa for your team

<p align="center">
  <img src="docs/mission.jpg" width="820" alt="A mission card open on a Mac desktop: You're Secret Santa for Riya, with a wish, likes, dislikes, a budget and the exchange date">
</p>

1. **Start a circle.** Sign in with Google, then pick a name, an exchange day and a budget. It takes about two minutes.
2. **Share one link.** Everyone who joins writes a wish, plus things they'd love and things they wouldn't.
3. **Hearth draws the names.** You get a mission with the name of your giftee and what they wished for. Read it on
   the website, or let the sleigh drop it under the tree on your Mac.
4. **Send a note.** You can write your giftee one short note a day. It arrives at 7 the next morning with a North
   Pole postmark and no name on it.
5. **Find out who it was.** On exchange day, a gold gift shows who your own Secret Santa was.

Some details organizers ask about:

| | |
| --- | --- |
| **Who can see the matches?** | Nobody in the circle, including the organizer. |
| **Someone joined late?** | The sleigh slots them in without changing a mission that someone has opened. |
| **How many people?** | From 3 up to 2,000. For more than one gift each, you need a few more: 5 people for 2 gifts, 7 for 3. |
| **Which dates?** | Any exchange at least 40 hours away, until 14 January 2027. |
| **Want to keep the mystery?** | Choose "only if both say yes", and names stay secret unless both people agree. |
| **What does it cost?** | It's free and has no ads. |

## The Mac app

<p align="center">
  <img src="docs/scene.png" width="700" alt="The fireplace, the cat asleep in a Santa hat, and the Christmas tree with gifts">
</p>

Close your lid at night. When you open it, Santa's sleigh flies across the top of your screen and drops a gift under
the tree. In between, there's plenty to poke at:

| You do | Hearth does |
| --- | --- |
| **Drag the fireplace** | The cat wakes up, walks over to it and settles down again |
| **Keep clicking the fire** | It roars higher until the flames lick out of the arch and the cat jumps |
| **Click the cat** | She waves, then stands up with both paws raised. Bother her too much and she gets grumpy |
| **Click the tree** | It shakes harder each time, then hops and bursts into confetti |
| **Drag through the snow by the fire** | A snowball rolls along and grows. Stack two or three for a snowman |
| **Click a snowman** | Its wardrobe opens. You earn new hats and scarves the longer Hearth runs |
| **Build a snowman beside the fire** | It melts into a puddle |
| **Annoy the cat near a snowman** | She knocks it over |

Hearth floats above your apps, or sits on the desktop only if you prefer. It stays out of full-screen apps and makes
no sound. Clicks pass through everywhere except the things you can touch.

<p align="center">
  <img src="docs/cat.png" width="49%" alt="The cat's poses: sitting, waving, paws up, grumpy, sleeping and walking">
  <img src="docs/blaze.png" width="43%" alt="The fireplace at full blaze, with flames spilling out of the arch">
</p>

### Install the Mac app

You need a Mac with Apple silicon (M1 or newer) and macOS 14 or later. Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/Chaitaneya/hearth/main/scripts/install.sh | bash
```

It downloads the latest release into your Applications folder and opens it. The script is short, so you can
[read it first](scripts/install.sh).

<details>
<summary><b>Prefer to download it in a browser?</b></summary>

Get `Hearth.zip` from the [latest release](https://github.com/Chaitaneya/hearth/releases/latest), unzip it, and move
`Hearth.app` to Applications. Apple hasn't notarized Hearth, so macOS warns you the first time you open it. Go to
**System Settings → Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.

</details>

<details>
<summary><b>Where are the settings, and how do I turn it off?</b></summary>

Hearth has no Dock icon. Click the **fireplace in the menu bar** at the top right of your screen.

- **Send Santa Now** drops a gift without putting your Mac to sleep.
- **Secret Santa** connects your Mac to your circle and opens your missions and notes.
- **Snow** has four modes: Always, Now and Then, Stopped and Off.
- **Cat** changes her coat, and **Size** makes everything smaller.
- **Turn Off for Today** hides Hearth until tomorrow. **Quit Hearth** closes it.

To remove it, quit Hearth and delete `Hearth.app`.

</details>

## What's live

| | |
| --- | --- |
| ✅ **Secret Santa circles** | Live on the website and in the Mac app: wishes, the draw, late joiners, notes and the reveal |
| ✅ **The Mac app** | Version 1.8: fireplace, tree, cat, snow, snowmen, decorations and gifts |
| ✅ **The Big Fire** | Leave one wish on the [website](https://santa.hearth-christmas.workers.dev/fire), and it turns up under strangers' trees |

### The Big Fire

You leave one wish with a first name and a city. Santa's sleigh carries it to strangers' Macs, and brings you theirs, up to
two a day. When no wishes are waiting, Santa leaves a note of his own.

- **Strangers stay strangers.** A card shows a first name, a place, the wish and a short note. Links, handles, emails and
  phone numbers are blocked.
- **Nothing is shown unchecked.** Every wish passes a word filter and an AI safety check first. If the AI can't answer, the
  wish waits.
- **One report hides a wish** from everybody until a person has looked at it.
- **You can change or delete your wish** at any time. It's for people aged 16 and over.
- **Don't want strangers' wishes?** Turn them off in the menu bar: **The Big Fire → Bring Me Strangers' Wishes**.

<p align="center">
  <img src="docs/card-sender.png" width="460" alt="A sample gift card styled as a postcard, with a wish, a first name and a city">
</p>

## Privacy

- In a circle, only your Secret Santa sees your wish, your likes and dislikes, and any links you add.
- The organizer sees who joined and whether each person has written a wish. They can't read it.
- Your email address stays hidden from everyone in your circle.
- Strangers see your Big Fire wish only if you leave one, and only the name, place, wish and note you typed.
- To fetch strangers' wishes, the Mac app checks in with Hearth's server every few hours, using a random key with no name on it.
- Hearth stores what it needs to run the exchange and the Big Fire, and I delete all of it on 15 January 2027.
- As with any hosted service, whoever runs the database could open it. The [privacy page](https://santa.hearth-christmas.workers.dev/privacy)
  covers this in plain words.

## How it's built

| Part | Made with |
| --- | --- |
| **Mac app** (`Sources/Hearth`) | Swift, AppKit and Core Animation, with no third-party packages |
| **Website** (`web/src`) | TypeScript and Vite, with a three.js pixel world on the home page |
| **API** (`web/worker`) | One Cloudflare Worker, which also draws names and reveals Santas on a 5-minute timer |
| **Database** (`supabase`) | Postgres on Supabase, with Google sign-in |

A few parts I'm proud of:

- **Code draws all the Mac app's art.** The cat is a 40×40 grid, scaled up with sharp edges, so the app ships no image files.
- **The app does almost nothing while idle.** Core Animation runs the fire, the lights and the breathing cat, so
  Hearth's own CPU use sits near 0% until it snows.
- **The draw happens inside one database transaction** and is checked against every rule before it's saved. The tests
  draw names for 2,000 people with 3 gifts each, and fire off joins, exits and draws at the same moment to look for races.

### Run it yourself

The Mac app needs Swift 5.9 or newer, from Xcode or the Command Line Tools:

```bash
git clone https://github.com/Chaitaneya/hearth.git
cd hearth
./build.sh
open Hearth.app
```

The website and API run on your machine with a throwaway database and fake sign-ins, so you don't need any accounts.
You need Node and Postgres (`brew install node postgresql@17`, with Postgres on your PATH):

```bash
cd web
npm install
npm run local              # the whole site on http://localhost:8790
```

The tests need no accounts either. Run them from the top folder:

```bash
supabase/test/run.sh       # database rules and races
web/test/run-api.sh        # the API, end to end
```

There's more in the [web README](web/README.md), and the early thinking is in the [original plan](docs/v1-plan.md).

---

<p align="center">
  Made by <a href="https://github.com/Chaitaneya">Chaitanya Pareek</a>. Stay cozy. 🔥🐈🎄
</p>
