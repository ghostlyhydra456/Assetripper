HYDRA GAME UNPACKER  -  by GhostlyHydra
=======================================

What it does
------------
Point it at a game. It figures out which engine the game was made with, then
downloads and runs the right free, open-source tool to take the game apart:
maps/levels, characters and models, textures, sounds, and the game code.
Where the engine allows it, it also packs your changes back in as a mod.

  Engine               Maps/models/textures   Code / mechanics            Put changes back in
  -------------------  ---------------------  --------------------------  ------------------------------
  Unity (Mono)         AssetRipper            dnSpy - edit + save code    dnSpy save / BepInEx mods
  Unity (IL2CPP)       AssetRipper            Il2CppDumper (names only)   BepInEx 6 plugins
  Unreal 4 / 5         FModel, repak          not recoverable; UE4SS      repak -> Paks\~mods
  Godot 3 / 4          GDRE Tools (full)      readable .gd scripts        GDRE patched .pck
  PS2 / PSP / PC ISO   built-in disc reader   -                           -
  PS1 .bin/.cue        built-in disc reader   -                           -
  Xbox (XISO)          built-in Xbox reader   -                           -
  GameCube / Wii       Dolphin (auto-download)-                           -
   (.iso .rvz .wbfs .gcz .ciso .wia)
  AFS archives         AFS Packer (auto)      -                           AFS Packer rebuild
  (PS2/GC/Dreamcast,
   e.g. Digimon World 4)


First time setup (Windows 10 / 11)
----------------------------------
1. Unzip this whole folder somewhere you keep programs (e.g. Documents\HydraGameUnpacker).
2. Double-click  "Start Hydra Game Unpacker.bat".
   - If Windows SmartScreen says "Windows protected your PC", click More info > Run anyway.
     (It's a plain-text script - you can open HydraGameUnpacker.ps1 in Notepad and read every line.)
3. Optional: put your GhostlyHydra logo in this folder named  logo.png  and it shows in the header.

Nothing else to install. The tools download into the "tools" folder the first time
each one is needed (Dolphin included, for GameCube / Wii discs). Some of them need extra free Microsoft runtimes - if one won't
open, it will say which one to install.


The easy way: GET MODELS & CODE
-------------------------------
Pick a game, then press the big green "GET MODELS & CODE" button. It does every
step by itself and opens a "My Fan Game Kit" folder sorted into:
  Models, Textures, Audio, Video, Maps, Code, Data   + START HERE.txt
START HERE tells you what's inside and what to do next (Blender / Unreal / reading
the code). The folders are links, so they take no extra disk space.

What it can get, by game type:
  Unity    models, textures, sounds (AssetRipper) + the full C# code (dnSpy)
  Godot    the whole project: models, scenes/maps, textures, readable scripts
  Unreal   opens FModel for you (it has no automatic mode); export there, press
           the button again and it sorts what you exported
  Discs    every file + AFS archives; models/textures converted with Noesis when
           Noesis knows the format (many older games use their own formats)

Games with their own built-in converter (made for this app):
  Fuzion Frenzy (Xbox)  .xbp packages -> models (.obj + textures), textures (.png),
                        and the party boards / minigame setups as readable text
                        (.lnd .lom .cfg) - look in Maps and Data, PLUS the 6 party
                        arenas and every minigame level as whole 3D maps (.glb, moving
                        gates animated) in Models\Fuzion Frenzy maps
  Transformers (PS2)    TFA.ZIP -> all 61 robots (playable Autobots, 28 Mini-Cons,
                        Decepticons, enemies) as .glb with textures + animations
  Dino Thunder (GC)     files\streams\*.DFF -> 268 models (zords, Megazords, boss,
                        enemies, props) as .glb with textures + animations
  Tokobot (PSP)         psp_project.fhd/.bin -> every stage map and prop as .obj
                        (Maps / Models), object placements (.olp) and camera /
                        collision (.rct) files, textures (.gim, via Noesis)
  Monster Hunter Freedom Unite (PSP)
                        DATA.BIN -> every model as .glb (textures, a real skeleton and
                        the game's animations built in) and every texture as .png,
                        plus the code overlays and sounds. Every model is checked by
                        shape before the run is called finished (see EXPORT REPORT.txt)
                        The monsters are the models that carry animation (68 of them,
                        each with its whole move list built in). Weapons, props and
                        armour pieces are rigid - every vertex follows one bone - so in
                        Unreal you attach them to a hunter bone and let his motion move
                        them, instead of animating them on their own
  To study Tokobot's mechanics (code): the PSP program (EBOOT.BIN) is encrypted.
    1. In PPSSPP: Settings > Tools > Developer tools > "Dump decrypted EBOOT.BIN
       on game boot" = on, then start the game once.
    2. The decrypted file appears in PPSSPP's memstick\PSP\SYSTEM\DUMP folder.
    3. Open it in Ghidra with the free "ghidra-allegrex" (PSP) plugin.


Study tools + notes (work without Claude)
-----------------------------------------
"Study Notes" (in this folder) explains, in plain English, what was learned from
Tokobot, Fuzion Frenzy and Transformers. GET MODELS & CODE also copies the right
notes into each game's kit.
The study tools are in tools-src\Python - each starts with a long explanation of how
that game stores its files, and every step is commented, so you can learn from them
and change them in Notepad:
  hydra_transformers.py   Transformers: all 61 robots -> .glb with textures + animations
  hydra_tokobot_study.py  Tokobot: game text (help pages), puzzle pieces, room contents
  hydra_fuzion_study.py   Fuzion Frenzy: 48 minigame rules, arena scripts, scoring files
  hydra_fuzion_maps.py    Fuzion Frenzy: the 6 party arenas + every minigame level as 3D maps
  hydra_fuzion_party.py   Fuzion Frenzy: the FF Party Pack for the mydigimonworld5 Unreal Party Mode
  hydra_dinothunder.py    Power Rangers Dino Thunder: zords, Megazords, Zeltrax, enemies,
                          props -> .glb with textures + animations
  hydra_mhfu.py           Monster Hunter Freedom Unite: unlocks DATA.BIN, every model ->
                          .glb with textures, skin and animations, every texture -> .png.
                          --check <models folder> checks meshes by shape, --render=N draws them,
                          --min-bones=16 leaves out the equipment band (2-11 bone rigs)
  mhfu_motion.py          Monster Hunter Freedom Unite: writes new animation in the game's
                          own motion format from keyframes, or from a .json file, for the
                          animation synthesizer. Of the game's 9147 animation blocks,
                          the 4745 in this layout are rebuilt byte for byte (4742 of
                          them exactly); the rest use a variant header it does not
                          reproduce yet. blend_moves() crossfades two moves into one
  hydra_gow.py            God of War: Ghost of Sparta (PSP): lists a PSP ISO, unpacks the
                          "Pack" containers inside the game's .BIN files into their chunks
                          by type (meshes, skeletons, animation clips), and reports what
                          the 446 Pack files hold. The chunk inside is not decoded yet
  gow_anim.py             God of War: Ghost of Sparta (PSP): walks one chunk's block tree and
                          names what it finds - joint lists, clip name strings, numeric
                          blocks. Every block starts (total, data, extra, type) with
                          total = data + 16; the key layout in the numeric blocks is unsolved
  gow_clips.py            God of War: Ghost of Sparta (PSP): lists the animation names inside
                          the game's clip chunks (4,487 of them, mostly cam_/pblend_/nis_) and
                          finds clips by word, e.g. gow_clips.py "<iso>" attack combo
  gow_runtime.py          God of War: Ghost of Sparta (PSP): records Kratos' joint matrices
                          out of PPSSPP while an attack plays, then writes them as a glTF
                          animation. capture / scan / export; --selftest checks the maths
  gltf_fuse.py            Fuses two skinned .glb models onto one skeleton, so a second body,
                          pair of wings or weapon rides the first model's bones - and can
                          crossfade two of its animations into a brand new one (--blend A B)
  gltf_chimera.py         Builds one creature out of several exported models by keeping the
                          head from one, wings from another, tail from a third - the same
                          idea as the 2D Pokemon fusions, in 3D. Splits each model into
                          head/body/wings/legs/tail by where the parts sit, so the result is
                          one mesh on one skeleton, not two models stacked. --palette takes a
                          donor's colour ramp and repaints the whole creature with it while
                          keeping the shading, which is what turns a part swap into a new
                          species
  gltf_sprite.py          Makes the "fusion sprite": one creature's body wearing another
                          creature's head, drawn as one picture from three sides. The body
                          stays whole and the head is scaled onto its skull, which is how
                          the 2D Pokemon fusions look; works on .glb and .obj so Monster
                          Hunter, Bakugan and Dino Thunder can be mixed. Reads the shape to
                          decide whether the donor's head is at the top or the front, and
                          --batch pairs two folders off against each other
  gltf_mix_random.py      Rolls random part mixes for you to pick from: each creature keeps its
                          body and takes a head, wings and tail from three other monsters,
                          repainted in the head donor's colours. Only mixes donors on the same
                          rig, so the borrowed parts move with the host's bones
  gltf_build.py           Builds a rigged, animated creature out of nothing but numbers - no
                          source model, no Blender. 24 bones, a tapering body, wings, a skull
                          with a hinged jaw and four legs; idle, attack and a walk cycle with
                          planted feet solved by two-bone IK. Written straight to .glb. This
                          is the one tool here that does not borrow someone else's skeleton
  gltf_pile.py            Builds a creature buried under a heap of armour plates, blades, spikes
                          and broken chunks - the assembled-pile look. Six palettes taken from
                          the reference sheet, rigged and animated like any other creature here.
                          Writes to Exports\built with a contact sheet beside them
  gltf_lowpoly.py         Sixteen low-poly creatures built from tubes, wedges and pyramids, taking
                          their shapes and signature parts from the Bakugan rips: four animals
                          (serpent-dragon, scorpion, turtle, crab) and eight characters (horned
                          knight with axe, three-headed hydra, plated stegosaur, gun turret,
                          centipede, reaper with scythe, hammer brute, spider mech, winged
                          dragon, mantis, beetle, rock golem). Each has its own skeleton at
                          1,400-3,900 triangles, with idle, attack and - where the legs are
                          two-boned - an IK walk cycle. A shared detail pass adds rivets and
                          trim bands sized from each bone's real surface. Flat normals are
                          written into every file, so the faceted look survives import into
                          Unreal or Blender instead of being averaged away
  gltf_mix_clean.py       Rolls random mixes and throws away the bad ones: each candidate is
                          drawn, its silhouette measured per view, and only mixes that come out
                          as one solid blob are kept - no piece floating beside the body. Use
                          this when you want a pile of clean creatures to pick from
  gltf_parts.py           Splits one exported character into head / body / wings / legs / tail
                          as separate objects, for kit-bashing in Blender - the normal export
                          is a single object with 134 material slots, which is no use when you
                          want to take the wings off one creature and put them on another.
                          The rigged version keeps the skeleton and every animation; --static
                          strips both so the parts can be dragged around and welded
  mhfu_pack.py            Monster Hunter Freedom Unite: builds a .pac package from parts,
                          swaps a new move into a character or monster package, and can
                          scramble it ready to be written back into DATA.BIN
The first time one is needed, the app downloads a private copy of Python (with numpy
and Pillow) into tools\Python. Nothing else on your computer is changed.
Run one by hand: open Command Prompt in this folder, then e.g.
  tools\Python\python.exe tools-src\Python\hydra_transformers.py "<disc_files>" "<output>"

How to use it (step by step)
----------------------------
1. Click "Pick folder" and choose the folder that has the game's .exe
   (Steam: right-click the game > Manage > Browse local files).
   Or drag the game folder / .pck / .pak / disc image onto the window.
2. The yellow line tells you what engine it found.
3. Use the numbered buttons in order:
     1. Extract maps, models, textures
     2. Open code / mechanics
     3. Raw unpack (Unreal only)
     4. Build / repack a mod
     5. Install mod loader
   The log at the bottom tells you exactly what to click in each tool.
4. Everything it makes goes to  Documents\HydraUnpacker\<game name>.
5. "Restore originals" puts back any game code you changed.

Tip: copy the game to another folder before experimenting, so your installed copy stays clean.


AFS archives (Digimon World 4 and many other Sega-era / PS2 / GameCube games)
------------------------------------------------------------------------------
- Pick the .iso (or the folder it's in) and press "1. Extract". The disc files are
  copied out, then every AFS archive inside is unpacked automatically into
  Documents\HydraUnpacker\<game>\afs_extracted.
- You can also pick a single .afs file, or any folder that contains AFS archives.
- "3. Raw unpack / info" lists what's inside each archive (names, sizes, dates).
- "4. Build / repack a mod": edit files in an unpacked archive folder, pick that
  folder, and a rebuilt archive with the same name goes to the "rebuilt" folder.
  Keep the .json file next to each unpacked folder - it holds the original file
  order and settings the game needs.
- The first time, AFS Packer is built on your PC from its source code (a few
  seconds, no download, no .NET install).
- Command line, same as the original tool:  AFSPacker.bat -e / -c / -i


Console discs - what "extract" gets you
---------------------------------------
Console games are compiled for that console's chip, so there is no one-click
"decompile" like Unity or Godot. What the app does: copies every file off the
disc and unpacks any AFS archives. Models, maps and textures are then inside the
game's own file types. For most popular games the community has already made a
tool for those - search "<game name> modding tools" or "<game name> model viewer".
To study the game's code, the main program (e.g. SLUS_xxx.xx on PS2, main.dol on
GameCube, default.xbe on Xbox) opens in Ghidra (free, from the NSA's GitHub).

Not covered yet: .chd / .cso compressed images (convert to .iso first with
chdman or a CSO tool), Nintendo DS / 3DS / Switch, and encrypted PS3 discs.


Ground rules
------------
- Use it on single-player games you own. Modding online games with anti-cheat
  can get your account banned.
- Extracted characters, maps, art and code still belong to the studio that made
  the game. Fine for learning, personal mods and studying how mechanics work.
  Anything you sell or put in your own game should be your own work.


Tools it uses (all free and open source)
----------------------------------------
AssetRipper, dnSpyEx, Il2CppDumper, BepInEx, FModel, repak, UE4SS,
Godot RE Tools (gdsdecomp), Dolphin (DolphinTool), 7-Zip (7zr, to unpack Dolphin),
Noesis by Rich Whitehouse (freeware model converter),
and AFS Packer + AFSLib by MaikelChan
(MIT license - included in tools-src\AFS, converted to older C# syntax so
Windows can build it without extra installs). Credit to their authors.
