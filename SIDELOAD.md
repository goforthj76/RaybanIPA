# Building RayVision for SideStore and LiveContainer

These are source files. GitHub Actions or Xcode must compile them before installation.

## GitHub Actions from a phone

If the source is already in the private repo, open Actions → Build RayVision → latest run. If the repo is empty, use the two downloads RayVision-source.zip and ipa.yml.

1. Create a private GitHub repo with main as the default branch. On the repository page use Add file → Upload files to upload **RayVision-source.zip** unchanged at the top level. Commit to main.
2. Go to Actions → set up a workflow yourself. Name the file **ipa.yml** under .github/workflows/. Replace the template with the complete text of the separate ipa.yml download. Commit to main. GitHub macOS runner usage may incur charges.
3. Wait for Actions → Build RayVision. Open the run and download the RayVision-unsigned artifact. Extract the outer archive in Files. Keep each .ipa intact. Artifacts expire after seven days. If the build fails, open the failed step and save the first compiler error.
4. Import RayVision.ipa with SideStore's plus button for ordinary signing, or import RayVision-LiveContainer.ipa into LiveContainer as a guest. The guest uses a separate bundle ID and waits until Pair before initializing Meta DAT. Both require iOS 18+. No signing keys or AI keys are needed in GitHub.
5. Check the actual Bluetooth, camera, Local Network and microphone prompts on your phone. The host or re-signing profile may lack Hotspot Configuration, Access Wi-Fi Information, callback URL handling or Keychain access. Try the photo picker independently. For complete entitlements use the Xcode signing instructions in README.md.

## macOS

From the extracted source root run `bash build-ipa.sh`. The script runs portable tests and builds two unsigned iPhoneOS release binaries with Xcode. It checks arm64, bundle IDs, Meta framework files and zip integrity before reporting each IPA in dist/. The dashboard installation and end-to-end pairing still require the physical phone.
