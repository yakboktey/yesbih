# MLSkin — MLBB iOS 2.2.38 · arm64 · min 13.0 · dylib only

## Goal
Client-side skin unlocker for a sideloaded, decrypted MLBB IPA (private cert, ksign).
Ownership checks forced true so any skin is selectable; a per-hero chosen skin ID is
pushed through the game's own setter. Not a replacer: the real ID is in use, so native
stage logic (Fanny legend form 2 on stacks) works instead of being forced.

## Constraints
No Mac/PC — GitHub Actions (macos-14, Theos) builds the dylib. Non-jailbroken device,
so no Substrate: il2cpp API is resolved with dlsym, methods patched by inline
`mov w0,#1; ret` write into __TEXT (vm_protect, VM_PROT_COPY). No Dobby dependency.

## Architecture
- `init`: dlsym all 14 il2cpp entry points; if any missing, log `il2cpp MISSING` and stop.
- `discover()`: walks every assembly/image/class; for classes whose name contains
  "skin", logs every method (`M Class::name/paramCount @addr`) and field (`F Class::field`).
  Cap 5000. Runs on a background queue at launch.
- `apply()`: every 3 s and on toggle-on. Resolves each `unlock.plist` entry, patches it
  to return true (idempotent via gDone). Then resolves `SkinManager::SetSkin` and
  il2cpp_runtime_invoke(heroId, skinId) per `equip.plist` entry.
- Overlay: 48x48 UIWindow at UIWindowLevelAlert+1 so only the icon eats touches.
  Tap = injection on/off (persisted, MLInjection). Long-press = hide (session only).
  Wrench SF Symbol, green/red border by state. Position persisted (MLIconX/Y).
- Log: Documents/MLSkins/mls.log, 512 KB rolling.

## Files
Makefile, MLSkin.m, .github/workflows/build.yml, DEVLOG.md, plists/{unlock,equip}.plist.
Runtime files live in Documents/MLSkins/ on device — NOT in the repo.

## Known unverified
- `SkinManager::SetSkin` name and its (int,int) signature are guesses.
- `SkinData::IsSkinUnlocked` is a guess.
- Field names for heroId/skinId unknown until the discovery log is read.
- MethodInfo->methodPointer assumed at offset 0.
- If il2cpp is not exported, switch from dlsym to offsets found in __TEXT.

## Next steps
1. Read mls.log; fill unlock.plist with real ownership methods; fix the setter.
2. If the setter path is server-authoritative, fall back to patching the skin-ID getter
   used by the renderer (candidates will be in the `M …::get_Skin*` / `get_CurSkin` lines).
3. Optional: keep the open/stat redirect layer as a fallback for bundles the CDN refuses
   to fetch for unowned skins.
4. Per-hero toggles, in-app map editor, manifest size check.

## Ban surface
Client-side only; skins are not server-validated. No Substrate, no Frida, stripped,
hidden visibility. Never touch stats.
