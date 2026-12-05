# Velvet UI handoff
The approved mockup in references/approved-mockup.png is the visual authority. Individual crops are reference images, not production backgrounds. Rebuild all text and controls as accessible native Flutter widgets. Do not bake mockup text into assets.

Use the supplied Dart theme and original SVG starter ornaments as editable starting points, not a finished application. Recreate the reference's richer filigree, chains, smoke and roses as separate licensed or original assets. Fonts are not bundled: obtain licensed UnifrakturMaguntia, Pirata One, Cormorant Garamond and Manrope, register them in pubspec.yaml and retain licences. No runtime font downloads.

## Corrections to the reference
The mockup is older than the final lifecycle requirements: locking the phone or switching apps does NOT stop a session. Use actual termination reasons and neutral safety copy. Replace Lovense-only pairing copy with compatible-device wording. Device names, battery, graphs, ratings and times are illustrative only. The graph must reflect actual data. Keep Pineapples centred without an emblem. Settings is absent from the latest montage: implement it using the same design system and the master specification. Safety messages must be plain and legible, without persona. Use responsive layouts, Android safe areas, 48dp minimum touch targets and reduced motion. Do not use the mockup aspect ratio as a fixed device layout.

## Integration
Copy templates/velvet_theme.dart into the Flutter UI theme folder, register SVG assets with a suitable local renderer, and connect callbacks to real application state. The sample components are not compiled or tested here. Keep the master development specification authoritative for behaviour, safety and storage. Do not treat decorative templates as a functioning controller.
