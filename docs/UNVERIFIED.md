# Findings that are NOT part of the deployment work yet

These came up during research. None is verified on the target device. They are recorded here so they do not leak
into the Google deployment code by accident.

## FCM Guard / `MILLET_NO_RESTRICT_APP`
A community project reports that HyperOS 3 CN keeps Play Services in a private "no restrict" list
(`Settings.System.MILLET_NO_RESTRICT_APP`) and that adding `com.google.android.gms` keeps push connections alive.
Not tested, not implemented. If verified on the target build it belongs in the notification fix, separate from
package deployment.

## Play Services as an APEX
The newest MindTheGapps branch ships Play Services as an APEX in `product/apex`. Systemless APEX deployment is
unsupported here. APEX builds are refused by the planner whether or not a manifest marks them unsupported.

## Boot-time-only mechanisms in the reference
An init script, an fs-verity certificate and the APEX itself are read before a root manager mounts modules. Whether
Play Services needs them on HyperOS CN is unknown.

## Default permissions
The reference ships a default-permissions file. As far as is known, Android applies such files on first boot or
after an OTA only. HyperGSM therefore uses `post_boot_grants` (granted once per build).

## Overlays
The reference builds framework overlays for Google (location providers and similar). Xiaomi CN ROMs configure these
differently. Overlays are not deployed. Test location without them first.

## Other
- Chrome builds may depend on the Trichrome library.
- Google Password Manager is a Play Services feature, not a package.

## Reference files not yet reviewed
The actual MindTheGapps permission and sysconfig XML files have not been read: automated access to the repository's
directory pages is blocked. A build log of an older (Android 13) MindTheGapps zip lists these names, which is all that is
known: privapp-permissions for system_ext and for product, default-permissions, a Google sysconfig, a build properties
file, a hidden-API allowlist, an init script and an fs-verity certificate, laid out under `system/product` and
`system/system_ext`. The repository's license has not been confirmed either. Do not bundle any of these files until the
user supplies them and their terms are recorded.

## Gemini, Quick Share, Google Weather, Google Clock (Full profile)
- Gemini: package name unverified. Making it the assistant on a CN ROM may need the Google app and the assistant role.
- Quick Share: a Play Services feature, not a package. The CN-ROM toggle approach depends on an example the user has.
- Google Weather: package name unverified.
- Google Clock: the name `com.google.android.deskclock` appears in a Pixel device tree's default-permissions file.
All four are empty skeleton entries: nothing can deploy until a verified, pinned build exists.
