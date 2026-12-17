# Awake-AshSynth

![awake-ashsynth on norns](https://raw.githubusercontent.com/nunosmash/Awake-AshSynth/main/awake-ashsynth.png)

**Demos:** [Demo 1](https://youtu.be/Gphk6wk1QOY) · [Demo 2](https://youtu.be/F8X9G1MMsH0)

A norns script that pairs the **Awake sequencer** with the **AshSynth engine**.  
It follows the same sequencing structure as `awake-passersby`, but uses the **Ash** engine instead of Passersby.

---

## Live 1.1

Update the main Lua script and the files in `lib/` together. Keep your installed Ash engine and saved presets. New patches default to **Legato** glide.

- **TouchOSC and grid** · The current pattern appears on load and after preset changes, even with the transport stopped. The playhead follows sequencer steps independently of the norns display timer. If a tablet reconnects with a blank grid, run `awake_grid_resync()` once in Maiden’s Lua console.
- **External MIDI clock** · Choose the input under **midi in device**. Start resets the pattern to step one. Continue advances from the stopped position. The measured tempo sets note length and synced delay time.
- **MIDI burst guard** · Enabled by default. Once tempo is measured, a step arriving less than 35% of a normal step after the previous one advances the pattern without a new attack. Switch it off to play every step.
- **Preset recall** · **preset PC channel** defaults to **5**. Select **All** to accept Program Change on every channel as in earlier versions. PC 0–15 recall presets 01–16. Repeated recalls of the same program within 250 ms are ignored.

---

## Overview

Awake uses **two overlapping sequencers**:

| Layer | Role |
|-------|------|
| **Top (one)** | Melody. Sound only triggers when this layer has a note |
| **Bottom (two)** | Pitch offset. **Added** to the top layer to set the final pitch |

```
final pitch = scale[ one[step] + two[step] ]
```

A bottom value of `0` is not a rest — it means **offset 0**. If the top layer has a note, sound still plays even when the bottom is `0`.

---

## Requirements

- norns
- **ashsynth** must also be installed (`ashsynth/lib/Engine_Ash.sc`)
- The SuperCollider engine file should live in **ashsynth only**. A separate `Engine_Ash.sc` inside `awake-ashsynth` will cause duplicate engine errors
- Grid (optional): monome grid or **toga** integration
- `lib/ash_engine.lua` and `lib/beatclock-crow.lua` are included in this script

### Installation

```
norns/dust/code/awake-ashsynth/   ← this script
norns/dust/code/ashsynth/         ← Ash engine (required)
```

---

## Engine / Sound

- **Engine**: `engine.name = "Ash"` — same as ashsynth
- **Parameters**: `lib/ash_engine.lua` — same Ash parameter set as ashsynth
- **Differences from ashsynth**
  - No awake halfsecond (softcut) delay loop — direct engine output
  - Untied notes retrigger the envelope with a 3 ms gap between `noteOff` and `noteOn`.
  - **TIE** support for legato / glide between steps
  - SOUND mode shortcuts: cutoff, reso, drive, reverb, delay, fdbk

---

## Controls

**E1** cycles modes: `STEP` → `LOOP` → `SOUND` → `OPTION`

### STEP

| Input | Action |
|-------|--------|
| E2 | Move edit position |
| E3 | Change note value (current channel: one / two) |
| K2 | Switch one ↔ two channel |
| K2 + K1 hold | Clear entire pattern (including TIE) |
| K3 | Morph (current channel) |
| K3 + K1 hold | Random (resets TIE) |
| K1 hold + E2 | Probability |

### LOOP

| Input | Action |
|-------|--------|
| E2 | Top loop length |
| E3 | Bottom loop length |
| K2 | Reset playhead |
| K2 + K1 hold | Reset clock |
| K3 | Random jump |

### SOUND

| Input | Action |
|-------|--------|
| K2 / K3 | Select parameter pair |
| E2 / E3 | Adjust selected Ash parameters |

Shortcuts: **cutoff**, **reso**, **drive**, **reverb**, **delay**, **fdbk**

### OPTION

| Input | Action |
|-------|--------|
| E2 | BPM |
| E3 | Root note |
| K1 hold + E2 | Step length |
| K1 hold + E3 | Scale |

---

## Grid (toga / monome)

### Note editing

- **Top 8 rows** (or upper half of a 16-row grid): `one` pattern
- **Bottom 8 rows** (or lower half of a 16-row grid): `two` pattern
- Press a step (column) to toggle a note. Press again to delete

On an 8-row grid, use K2 to switch between one / two.

---

## TIE (legato)

**TIE** connects a note to the next step. The gate stays open and the envelope continues. Set **Glide Mode** to **Legato** and raise **glide** in params to hear pitch slides on tied notes.

### How to toggle

1. Hold **K1**
2. Press a **step column** on the grid (the step must already have a note)
3. Press again to turn TIE off

Works on **top** or **bottom** layer. On a 16-row grid, use the upper half for top TIE and the lower half for bottom TIE.

### What TIE does

A tie on either layer connects the current note to the next top-layer note. A bottom-layer tie requires a nonzero offset on the current step. The next pitch uses the new values from both layers, including a bottom offset of zero. A rest in the top layer ends the tie. A tied note at the same pitch holds the existing MIDI note.

### Visual feedback

| Display | Normal note | TIE step |
|---------|-------------|----------|
| **Grid** | Bright cell at note position | Entire **column** dim; **note cell off** |
| **norns screen** | Horizontal note bar | Dim **vertical line**; note bar dark |
| **Playback** | — | Current step highlighted on top of TIE display |

### Glide

| Glide Mode | Behavior |
|------------|----------|
| **All** | Glide on every step |
| **Legato** *(default)* | Glide only on TIE-connected steps |

Without TIE, each step is a fresh attack. With TIE + Legato + glide, pitch slides into the next step.

### Examples

**Bottom layer glide** (common case — top holds, bottom moves):

```
Top (one):    3   3   3   3
Bottom (two): 2   5   7   0
TIE:              ●       (TIE on step 2 → legs into step 3)

→ pitch glides from scale[3+5] to scale[3+7]
```

**Top layer glide**:

```
Top (one):    2   5   7   4
TIE:          ●   ●
Bottom (two): 0   0   0   0

→ melody glides across tied top steps
```

### TIE is cleared when

- The note on that step is deleted
- **K2 + K1 hold** clear pattern
- **K3 + K1 hold** random

TIE state is saved with norns params / presets on your device.

---

## MIDI output

params **output**: audio / midi / audio + midi / crow, etc.

Save presets under `dust/data/awake-ashsynth/` on your norns. See [Live 1.1](#live-11) for Program Change settings.

---

## vs. awake-passersby

| | awake-passersby | awake-ashsynth |
|--|-----------------|----------------|
| Engine | Passersby | **Ash** (ashsynth) |
| Delay | halfsecond softcut | Engine delay only |
| SOUND shortcuts | filter, resonance, lfo rate, lfo depth, delay, delay fb | cutoff, reso, drive, reverb, delay, fdbk |
| TIE / legato | No | **Yes** |
| Pattern editing | Two layers | Two layers with per-step ties |

---

## File structure

```
awake-ashsynth/
├── awake-ashsynth.lua      # main script
└── lib/
    ├── ash_engine.lua      # Ash params & engine bridge
    └── beatclock-crow.lua  # clock

ashsynth/
├── ashsynth.lua            # main script
└── lib/
    ├── ash_engine.lua      # Ash params & engine bridge
    └── Engine_Ash.sc       # engine
```

Presets are saved locally on norns under `dust/data/awake-ashsynth/` (not included in this repo).

---

## License

This project is licensed under the **GNU General Public License v3.0 (GPL-3.0)**.  
See [LICENSE](LICENSE) for the full text.

### Third-party components

| Component | License | Notes |
|-----------|---------|-------|
| [awake](https://github.com/tehn/awake) | GPL-3.0 (norns ecosystem) | Sequencer structure & UI |
| [awake-passersby](https://github.com/nattog/awake-passersby) | GPL-3.0 | Direct basis for this script |
| [passersby](https://github.com/markwheeler/passersby) | GPL-3.0 | awake-passersby engine reference |
| [ashsynth](https://github.com/nunosmash/ashsynth) | Apache 2.0 | `lib/ash_engine.lua`; requires `Engine_Ash.sc` from ashsynth |

`lib/ash_engine.lua` is derived from ashsynth (Apache 2.0) and is included in this GPL-3.0 distribution per Apache–GPL compatibility.

---

## Credits

- Awake sequencer: [@tehn](https://github.com/tehn)
- Based on [awake-passersby](https://github.com/nattog/awake-passersby) / [awake](https://github.com/tehn/awake)
- Ash engine: [ashsynth](https://github.com/nunosmash/ashsynth)
