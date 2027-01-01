title: Translating
order: 7
description: Correct a translation of Faster Spotify or add a language.

The app speaks 22 languages. No native speaker has checked them yet, so corrections are very welcome.

## Correct a text

1. Find the file of your language in [mac/lang](https://github.com/benjaminxie1/faster-spotify/tree/main/mac/lang), such as `de.strings`.
2. Each line has the English text, then the translation. Change only the second part, and keep signs such as `%@` and `%lld`.
3. Open a pull request, or send the better wording in a [translation issue](https://github.com/benjaminxie1/faster-spotify/issues/new/choose).

## Check it

With Xcode installed, from the `mac` folder:

```
python3 lang.py
bash ui.sh
"Faster Spotify.app/Contents/MacOS/Faster Spotify" --lang-test -AppleLanguages "(de)"
```

The last command reads the whole app in that language without showing a window, and names texts that are missing or do not fit.

## Another language

Copy `de.strings`, name it after the language's code and translate every line. Languages written from right to left are not supported yet.
