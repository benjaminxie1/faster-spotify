# Contributing

Bug reports, translations and pull requests are welcome.

## Report a problem

Look at [Troubleshooting](https://benjaminxie1.github.io/faster-spotify/troubleshooting/) first, then [open an issue](https://github.com/benjaminxie1/faster-spotify/issues/new/choose). Never post a client secret, Soloist key or sign-in. Report a security problem [privately](https://github.com/benjaminxie1/faster-spotify/security/advisories/new).

## Change the code

You need a Mac with Apple silicon and Xcode. Nothing else has to be installed, and no Spotify account is needed.

```sh
cd mac
bash ui.sh        # builds the app
cd ..
bash QUALITY_GATES.sh   # every check, hidden and silent
```

The [user guide](mac/README.md) describes the parts and the test commands.

- For a larger change, open an issue first, so that nobody works for nothing.
- Keep it small and fast: no packages, no timers while nothing happens, and nothing that slows down opening.
- Use only Spotify's official Web API and Soloist. Changes that use private addresses, unlock Premium or save Spotify's music cannot be accepted.
- Every icon needs a label under the pointer and a name for VoiceOver.
- Add a test that fails without your change.

## Translate

See [Translating](https://benjaminxie1.github.io/faster-spotify/translating/).
