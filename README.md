# Liquidum

Steam page: https://store.steampowered.com/app/2716690/Liquidum?utm_source=github
Play Store page: https://play.google.com/store/apps/details?id=com.marvelloussoft.liquidum&utm_source=github
App Store page: https://apps.apple.com/us/app/liquidum-nonogram/id6480063194

## Godot specifics

Built with Godot 4.8. The authoritative version is `config/features` in `project/project.godot`.

### Android Plugins

Vendored as `.aar` under `project/android/plugins`.

- Facebook SDK: https://github.com/quocsinh/godot-plugin-facebook
- Local notifications: https://github.com/kyoz/godot-local-notification
- Google Play Game Services: https://github.com/Iakobs/godot-google-play-game-services-android-plugin
- Google Play Billing: https://github.com/godot-sdk-integrations/godot-google-play-billing
- AdMob: https://github.com/poingstudios/godot-admob-android (upstream is archived)
- Google Play In-App Review
- Android Share

### Other plugins

- GodotSteam, as a GDExtension: https://godotsteam.com
- Playfab: https://github.com/Structed/godot-playfab
- Localization Editor, by Vladimir Petrenko: `project/addons/localization_editor`
