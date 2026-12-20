# Publishing a Weekharbor update

The app requests the [latest stable release](https://docs.github.com/en/rest/releases/releases#get-the-latest-release) from framewright-hub/Weekharbor only when the user asks. Use a new, increasing version for each update. Build-only changes don't trigger an offer.

1. Update MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml. Run `xcodegen generate`. Refresh the README, guides and release notes. Keep the bundle ID and test migration on a copy of a plan.
2. Run the tests in the README. From the repository root, build Release for Apple silicon and check the bundle.

```sh
xcodebuild -project Weekharbor.xcodeproj -scheme Weekharbor -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData build
app=DerivedData/Build/Products/Release/Weekharbor.app
codesign --verify --deep --strict "$app"
plutil -p "$app/Contents/Info.plist"
ditto -c -k --norsrc --keepParent "$app" Weekharbor-macOS-arm64.zip
shasum -a 256 Weekharbor-macOS-arm64.zip Docs/Weekharbor-User-Guide.pdf | sed 's@Docs/@@' > SHA256.txt
```

3. Run `WH_CASE=updates,tools,transfer Docs/RunInteractionAudit.sh "$app"` on a Mac with Accessibility access. The optional full suite also uses the mouse and keyboard. Inspect the archive for local files and check the source for secrets. Exclude ZIPs, build products and checksum files from the source commit.
4. After release approval, tag the tested commit as `vMAJOR.MINOR.PATCH`, for example `v1.1.0`. Create a draft release. Attach exactly one `Weekharbor-macOS-arm64.zip` (up to 100 MB), the guide and SHA256.txt. State signing and notarization status. Verify the uploaded files and GitHub's SHA-256 digest before marking it latest. Leave preview builds marked as prereleases.
5. Download the files anonymously into an empty folder and run `shasum -a 256 -c SHA256.txt`. Verify the extracted app and version. Check Tools in a packaged build. To test the live status after publication use `WH_CASE=updates WH_LIVE_UPDATE_EXPECT="up to date" Docs/RunInteractionAudit.sh "$app"`.

## Withdrawal

Retain a private copy of the tag, source, release text, ZIP and checksums. For a first release, restrict repository visibility if needed and withdraw the release from distribution. For later versions, restore the previous good release as latest and withdraw the affected one. Keep history and publish fixes under a higher version. Existing downloads cannot be recalled. Use the [recovery guide](Recovery.md) for local rollback.
