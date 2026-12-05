# VMPP – Video And Music Player Premium

נגן וידאו ומוזיקה **חינמי לחלוטין** לכל מכשיר. בנוי על אותו מנוע כמו VLC/mpv (libmpv + FFmpeg).

| מכשיר | קובץ |
|---|---|
| Android (טלפון, טאבלט) | `VMPP-android.apk` |
| **VMPP TV** (Android TV, Google TV, TV Box) | `VMPP-TV-android.apk` |
| Windows | `VMPP-windows.zip` |
| macOS | `VMPP-macos.zip` |
| Linux | `VMPP-linux-x64.tar.gz` (דורש `sudo apt install libmpv2 libtorrent-rasterbar2.0`) |
| iPhone / iPad | `VMPP-ios-unsigned.ipa` (התקנה עם AltStore / Sideloadly) |

הקבצים נבנים אוטומטית ב־GitHub Actions: **Actions → Build VMPP → Artifacts**.
דחיפת תגית (למשל `v1.0.0`) יוצרת Release עם כל הקבצים.

## פיצ'רים

- **כמעט כל פורמט**: MKV, MP4, AVI, MOV, WEBM, TS, FLV, WMV, HEVC/H.265, AV1, MP3, FLAC, WAV, OPUS, AAC ועוד, וגם סטרימים (HTTP, HLS, RTSP).
- **כתוביות מתוך הקובץ**: הנגן מציג את כל הכתוביות המוטמעות (MKV/MP4) ונותן לבחור ביניהן.
- **ייבוא כתוביות מקובץ** (SRT, ASS, SSA, VTT, SUB...), וטעינה אוטומטית של כתוביות עם אותו שם כמו הסרט.
- **התאמת כתוביות**: ברירת המחדל היא בלי רקע, עם קו מתאר שחור. אפשר לשנות סנכרון (±0.1 שנ'), גודל, צבע, רקע, הדגשה ומיקום, וגם **קידוד** (Windows‑1255 לכתוביות ישנות בעברית).
- בחירת רצועת שמע, סנכרון שמע, עוצמה עד 200%.
- **העברה אחורה וקדימה**: כפתורי ⏪10 ו־10⏩, הקשה כפולה על צד המסך, גרירה, וחיצים במקלדת.
- מהירות ניגון 0.25x–3x, זום ויחס תמונה, טיימר שינה, רשימת ניגון עם חזרה וערבוב.
- **טורנט ומגנט**: מדביקים קישור מגנט או מעלים קובץ ‎.torrent, והסרט מתחיל לפני שההורדה מסתיימת (מנוע libtorrent). אפשר גם לשדר אותו ל־VMPP TV.
- המשך צפייה מהמקום שבו עצרת, והיסטוריית קבצים אחרונים.
- **שיקוף לטלוויזיה**:
  - **VMPP TV (מומלץ)**: מתקינים את VMPP TV בטלוויזיה. הטלפון מוצא אותה ברשת ושולח אליה את הסרט ישירות באיכות מלאה, עם **אותן כתוביות שנבחרו בטלפון**: מתוך הקובץ, מקובץ שיובא, או כבויות. גם הסנכרון והעיצוב עוברים, ואפשר להחליף כתוביות מהשלט בטלפון. הטלפון משמש כשלט (הפעלה/השהיה, ⏪10/10⏩, פס התקדמות, עצירה).
  - **Smart TV (DLNA/UPnP)**: שולח את הסרט ישירות לטלוויזיה (Samsung, LG, Sony, Philips ועוד) ברשת ה־Wi‑Fi, עם הפעלה, השהיה ועצירה.
  - **שיקוף מסך**: פותח את Smart View / Cast באנדרואיד. ב־Windows: ‏Win+K. באפל: AirPlay.
  - **Bluetooth**: מעביר את השמע לאוזניות או לרמקול.
- ממשק בעברית ובאנגלית (RTL), ערכה כהה, תמיכה בשלט של Android TV.

> **הערה על Bluetooth**: Bluetooth לא מסוגל להעביר וידאו לטלוויזיה, רק שמע. לכן הווידאו נשלח לטלוויזיה ב־Wi‑Fi (DLNA או שיקוף מסך), והשמע יכול לעבור ב־Bluetooth.

## VMPP TV – איך משקפים

1. מתקינים את `VMPP-TV-android.apk` בטלוויזיה ופותחים את האפליקציה. על המסך תופיע כתובת, למשל `192.168.1.20:47800`.
   - אפשר להשתמש גם במחשב שמחובר לטלוויזיה: פותחים בו VMPP ולוחצים על **מצב VMPP TV**.
2. בטלפון פותחים סרט ב־VMPP, לוחצים על כפתור השיקוף ובוחרים **VMPP TV**.
3. הטלוויזיה אמורה להימצא אוטומטית. אם היא לא נמצאת, מקלידים בטלפון את הכתובת שמופיעה בטלוויזיה.

הטלפון והטלוויזיה צריכים להיות מחוברים לאותה רשת Wi‑Fi. הווידאו עובר ישירות מהטלפון לטלוויזיה, בלי שרת חיצוני ובלי אינטרנט.
שלט הטלוויזיה: אישור = הפעלה/השהיה, ←/→ = 10 שניות אחורה/קדימה, חזור = עצירה.

## בנייה מקומית

```bash
# Flutter (stable)
bash tool/setup_platforms.sh            # יוצר את תיקיות android/ios/windows/macos/linux
flutter pub get
flutter run                              # או: flutter build apk / windows / macos / linux / ios
flutter build apk -t lib/main_tv.dart    # VMPP TV
```

ב־Linux צריך קודם: `sudo apt install libmpv-dev mpv libasound2-dev libtorrent-rasterbar-dev libboost-dev libssl-dev libgtk-3-dev ninja-build clang cmake pkg-config`.

## מבנה הקוד

```
lib/
  main.dart           – אתחול האפליקציה, ערכת נושא ושפה
  home_page.dart      – מסך הבית: פתיחת קבצים, תיקיות, קישורים, אחרונים
  player_page.dart    – הנגן: כתוביות, רצועות, מהירות, שיקוף ועוד
  cast.dart           – שידור DLNA לטלוויזיה וקיצורי מערכת (Cast / Bluetooth)
  media_server.dart   – שרת קבצים קטן ברשת המקומית שמזרים את הסרט לטלוויזיה
  main_tv.dart        – נקודת הכניסה של אפליקציית VMPP TV
  tv/                 – VMPP TV: המקלט בטלוויזיה, חיפוש ברשת והשלט בטלפון
  settings.dart       – הגדרות שנשמרות במכשיר
  settings_page.dart  – מסך ההגדרות ועורך עיצוב הכתוביות
  l10n.dart           – תרגומים (עברית / English)
tool/setup_platforms.sh – יוצר ומתאים את קבצי הפלטפורמות (הרשאות, Android TV, שם האפליקציה)
```

רישיון: חינמי לשימוש. מנוע הניגון (libmpv/FFmpeg) מופץ תחת LGPL/GPL.
