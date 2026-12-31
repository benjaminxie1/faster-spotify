//! Streaming typed JSON parsers and normalization helpers for Spotify Web API payloads.
//!
//! Typed `serde::Deserialize` structs let `serde_json` skip unused fields (such as
//! 185-entry `available_markets` arrays on every track and album) directly in the
//! byte stream without building a heap-allocated `serde_json::Value` DOM tree.

use std::borrow::Cow;
use std::collections::HashSet;
use std::time::{Duration, SystemTime};

use needle_model::{Device, PlayerState, RepeatMode, Song};
use serde::Deserialize;
use serde_json::Value;

/// Normalize a track ID or URI into a `spotify:track:<id>` URI.
pub fn track_uri(id_or_uri: &str) -> String {
    let trimmed = id_or_uri.trim();
    if trimmed.starts_with("spotify:") {
        trimmed.to_string()
    } else {
        format!("spotify:track:{trimmed}")
    }
}

/// Normalize a playlist ID or URI into a `spotify:playlist:<id>` URI.
pub fn playlist_uri(id_or_uri: &str) -> String {
    let trimmed = id_or_uri.trim();
    if trimmed.starts_with("spotify:") {
        trimmed.to_string()
    } else {
        format!("spotify:playlist:{trimmed}")
    }
}

// ---------------------------------------------------------------------------
// Zero-DOM streaming wire structs & visitors:
// - Unknown fields skipped in-place (no Value DOM)
// - `BorrowedStr<'a>` calls `deserialize_str` so unescaped JSON strings truly
//   borrow from the input slice (unlike `std::borrow::Cow`'s default Deserialize)
// - No intermediate Vec for artists, images, or wrapped track pages
// ---------------------------------------------------------------------------

struct BorrowedStr<'a>(Cow<'a, str>);

impl<'a> BorrowedStr<'a> {
    fn as_str(&self) -> &str {
        &self.0
    }

    fn into_owned(self) -> String {
        self.0.into_owned()
    }
}

impl<'de: 'a, 'a> Deserialize<'de> for BorrowedStr<'a> {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct BorrowedStrVisitor<'a>(std::marker::PhantomData<&'a ()>);

        impl<'de: 'a, 'a> serde::de::Visitor<'de> for BorrowedStrVisitor<'a> {
            type Value = BorrowedStr<'a>;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("a string")
            }

            fn visit_borrowed_str<E>(self, v: &'de str) -> Result<Self::Value, E> {
                Ok(BorrowedStr(Cow::Borrowed(v)))
            }

            fn visit_str<E>(self, v: &str) -> Result<Self::Value, E> {
                Ok(BorrowedStr(Cow::Owned(v.to_owned())))
            }

            fn visit_string<E>(self, v: String) -> Result<Self::Value, E> {
                Ok(BorrowedStr(Cow::Owned(v)))
            }
        }

        deserializer.deserialize_str(BorrowedStrVisitor(std::marker::PhantomData))
    }
}

#[derive(Deserialize)]
struct RawImage<'a> {
    #[serde(borrow)]
    url: Option<BorrowedStr<'a>>,
}

struct LastImageUrl<'a>(Option<BorrowedStr<'a>>);

impl<'de: 'a, 'a> Deserialize<'de> for LastImageUrl<'a> {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct LastImageVisitor<'a>(std::marker::PhantomData<&'a ()>);

        impl<'de: 'a, 'a> serde::de::Visitor<'de> for LastImageVisitor<'a> {
            type Value = LastImageUrl<'a>;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an array of image objects")
            }

            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut last: Option<BorrowedStr<'a>> = None;
                while let Some(elem) = seq.next_element::<Option<RawImage<'a>>>()? {
                    if let Some(img) = elem {
                        last = img.url;
                    }
                }
                Ok(LastImageUrl(last))
            }
        }

        deserializer.deserialize_seq(LastImageVisitor(std::marker::PhantomData))
    }
}

#[derive(Deserialize)]
struct RawArtist<'a> {
    #[serde(borrow)]
    name: Option<BorrowedStr<'a>>,
}

struct JoinedArtists(String);

impl<'de> Deserialize<'de> for JoinedArtists {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct JoinedArtistsVisitor;

        impl<'de> serde::de::Visitor<'de> for JoinedArtistsVisitor {
            type Value = JoinedArtists;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an array of artist objects")
            }

            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut out = String::new();
                while let Some(elem) = seq.next_element::<Option<RawArtist<'de>>>()? {
                    if let Some(name) = elem.and_then(|a| a.name) {
                        let s = name.as_str();
                        if s.is_empty() {
                            continue;
                        }
                        if !out.is_empty() {
                            out.reserve(2 + s.len());
                            out.push_str(", ");
                        }
                        out.push_str(s);
                    }
                }
                Ok(JoinedArtists(out))
            }
        }

        deserializer.deserialize_seq(JoinedArtistsVisitor)
    }
}

#[derive(Deserialize)]
struct RawAlbum<'a> {
    #[serde(borrow)]
    name: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    images: Option<LastImageUrl<'a>>,
}

#[derive(Deserialize)]
struct RawOwner<'a> {
    #[serde(borrow)]
    display_name: Option<BorrowedStr<'a>>,
}

#[derive(Deserialize)]
struct RawTrackCandidate<'a> {
    #[serde(rename = "type", borrow)]
    kind: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    id: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    uri: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    name: Option<BorrowedStr<'a>>,
    artists: Option<JoinedArtists>,
    #[serde(borrow)]
    album: Option<RawAlbum<'a>>,
    duration_ms: Option<u64>,
}

impl RawTrackCandidate<'_> {
    fn into_song(self) -> Option<Song> {
        if let Some(kind) = self.kind.as_ref().map(BorrowedStr::as_str) {
            if kind != "track" {
                return None;
            }
        }
        let raw_id = self
            .id
            .as_ref()
            .map(BorrowedStr::as_str)
            .or_else(|| self.uri.as_ref().map(BorrowedStr::as_str))?;
        if raw_id.is_empty() {
            return None;
        }
        let title = self.name?.into_owned();
        let artist = self.artists.map(|a| a.0).unwrap_or_default();
        let (album, cover) = match self.album {
            Some(album) => {
                let name = album.name.map(BorrowedStr::into_owned).unwrap_or_default();
                let cover = album
                    .images
                    .and_then(|img| img.0)
                    .map(BorrowedStr::into_owned);
                (name, cover)
            }
            None => (String::new(), None),
        };
        let seconds = self
            .duration_ms
            .map(|ms| u32::try_from(ms / 1000).unwrap_or(u32::MAX))
            .unwrap_or(0);

        Some(Song {
            id: Song::bare_id(raw_id).to_string(),
            title,
            artist,
            album,
            seconds,
            cover,
        })
    }
}

#[derive(Deserialize)]
struct RawWrappedTrack<'a> {
    #[serde(borrow)]
    item: Option<RawTrackCandidate<'a>>,
    #[serde(borrow)]
    track: Option<RawTrackCandidate<'a>>,
}

impl RawWrappedTrack<'_> {
    fn into_song(self) -> Option<Song> {
        self.item
            .or(self.track)
            .and_then(RawTrackCandidate::into_song)
    }
}

struct WrappedSongList(Vec<Song>);

impl<'de> Deserialize<'de> for WrappedSongList {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ListVisitor;

        impl<'de> serde::de::Visitor<'de> for ListVisitor {
            type Value = WrappedSongList;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an array of wrapped tracks")
            }

            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut out = Vec::with_capacity(seq.size_hint().unwrap_or(50));
                while let Some(elem) = seq.next_element::<Option<RawWrappedTrack<'de>>>()? {
                    if let Some(song) = elem.and_then(RawWrappedTrack::into_song) {
                        out.push(song);
                    }
                }
                Ok(WrappedSongList(out))
            }
        }

        deserializer.deserialize_seq(ListVisitor)
    }
}

struct TrackSongList(Vec<Song>);

impl<'de> Deserialize<'de> for TrackSongList {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ListVisitor;

        impl<'de> serde::de::Visitor<'de> for ListVisitor {
            type Value = TrackSongList;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an array of tracks")
            }

            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut out = Vec::with_capacity(seq.size_hint().unwrap_or(10));
                while let Some(elem) = seq.next_element::<Option<RawTrackCandidate<'de>>>()? {
                    if let Some(song) = elem.and_then(RawTrackCandidate::into_song) {
                        out.push(song);
                    }
                }
                Ok(TrackSongList(out))
            }
        }

        deserializer.deserialize_seq(ListVisitor)
    }
}

#[derive(Deserialize)]
struct RawPlaylist<'a> {
    #[serde(borrow)]
    id: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    uri: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    name: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    owner: Option<RawOwner<'a>>,
    #[serde(borrow)]
    images: Option<LastImageUrl<'a>>,
}

impl RawPlaylist<'_> {
    fn into_song(self) -> Option<Song> {
        let raw_id = self
            .id
            .as_ref()
            .map(BorrowedStr::as_str)
            .or_else(|| self.uri.as_ref().map(BorrowedStr::as_str))?;
        if raw_id.is_empty() {
            return None;
        }
        let title = self.name?.into_owned();
        let artist = self
            .owner
            .and_then(|o| o.display_name)
            .map(BorrowedStr::into_owned)
            .unwrap_or_default();
        let cover = self
            .images
            .and_then(|img| img.0)
            .map(BorrowedStr::into_owned);

        Some(Song {
            id: Song::bare_id(raw_id).to_string(),
            title,
            artist,
            album: String::new(),
            seconds: 0,
            cover,
        })
    }
}

struct PlaylistList(Vec<Song>);

impl<'de> Deserialize<'de> for PlaylistList {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct ListVisitor;

        impl<'de> serde::de::Visitor<'de> for ListVisitor {
            type Value = PlaylistList;

            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("an array of playlists")
            }

            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut out = Vec::with_capacity(seq.size_hint().unwrap_or(50));
                while let Some(elem) = seq.next_element::<Option<RawPlaylist<'de>>>()? {
                    if let Some(pl) = elem.and_then(RawPlaylist::into_song) {
                        out.push(pl);
                    }
                }
                Ok(PlaylistList(out))
            }
        }

        deserializer.deserialize_seq(ListVisitor)
    }
}

#[derive(Deserialize)]
struct RawDevice<'a> {
    #[serde(borrow)]
    id: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    name: Option<BorrowedStr<'a>>,
    volume_percent: Option<u64>,
    is_active: Option<bool>,
    is_restricted: Option<bool>,
}

impl RawDevice<'_> {
    fn into_device(self) -> Option<Device> {
        let id = self.id?.into_owned();
        let name = self
            .name
            .map(BorrowedStr::into_owned)
            .unwrap_or_else(|| "Spotify".to_string());
        let volume = self.volume_percent.unwrap_or(0).min(100) as u8;
        Some(Device {
            id,
            name,
            volume,
            is_active: self.is_active.unwrap_or(false),
            is_restricted: self.is_restricted.unwrap_or(false),
        })
    }
}

#[derive(Deserialize)]
struct RawSearchTracks {
    items: Option<TrackSongList>,
}

#[derive(Deserialize)]
struct RawSearchResponse {
    tracks: Option<RawSearchTracks>,
}

#[derive(Deserialize)]
struct RawWrappedPage {
    items: Option<WrappedSongList>,
    next: Option<serde::de::IgnoredAny>,
}

#[derive(Deserialize)]
struct RawPlaylistPage {
    items: Option<PlaylistList>,
    total: Option<u32>,
}

#[derive(Deserialize)]
struct RawDevicesResponse<'a> {
    #[serde(borrow)]
    devices: Option<Vec<Option<RawDevice<'a>>>>,
}

#[derive(Deserialize)]
struct RawQueueResponse {
    queue: Option<TrackSongList>,
}

#[derive(Deserialize)]
struct RawPlaybackState<'a> {
    #[serde(borrow)]
    device: Option<RawDevice<'a>>,
    is_playing: Option<bool>,
    progress_ms: Option<u64>,
    shuffle_state: Option<bool>,
    #[serde(borrow)]
    repeat_state: Option<BorrowedStr<'a>>,
    #[serde(borrow)]
    item: Option<RawTrackCandidate<'a>>,
}

#[derive(Deserialize)]
struct RawErrorObject {
    message: Option<String>,
    reason: Option<String>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum RawErrorField {
    Object(RawErrorObject),
    Text(String),
}

#[derive(Deserialize)]
struct RawErrorEnvelope {
    error: Option<RawErrorField>,
    error_description: Option<String>,
}

/// Decode `GET /search` bytes directly into tracks without building a `Value` DOM.
pub fn decode_search_tracks(bytes: &[u8]) -> Result<Vec<Song>, serde_json::Error> {
    let resp: RawSearchResponse = serde_json::from_slice(bytes)?;
    Ok(resp
        .tracks
        .and_then(|t| t.items)
        .map(|list| list.0)
        .unwrap_or_default())
}

/// Decode `GET /me/player/recently-played` bytes and de-duplicate by title.
pub fn decode_recent_tracks(bytes: &[u8]) -> Result<Vec<Song>, serde_json::Error> {
    let page: RawWrappedPage = serde_json::from_slice(bytes)?;
    let songs = page.items.map(|list| list.0).unwrap_or_default();
    Ok(dedup_by_title(songs))
}

/// Decode paginated `GET /me/tracks` or `GET /playlists/{id}/items` bytes.
/// Returns `(songs, more)`.
pub fn decode_paged_tracks(bytes: &[u8]) -> Result<(Vec<Song>, bool), serde_json::Error> {
    let page: RawWrappedPage = serde_json::from_slice(bytes)?;
    let items = page.items.map(|list| list.0).unwrap_or_default();
    Ok((items, page.next.is_some()))
}

/// Decode paginated `GET /me/playlists` bytes. Returns `(playlists, total)`.
pub fn decode_playlist_page(bytes: &[u8]) -> Result<(Vec<Song>, u32), serde_json::Error> {
    let page: RawPlaylistPage = serde_json::from_slice(bytes)?;
    let items = page.items.map(|list| list.0).unwrap_or_default();
    Ok((items, page.total.unwrap_or(0)))
}

/// Decode `GET /me/player/devices` bytes directly into [`Device`] values.
pub fn decode_devices(bytes: &[u8]) -> Result<Vec<Device>, serde_json::Error> {
    let resp: RawDevicesResponse = serde_json::from_slice(bytes)?;
    Ok(resp
        .devices
        .map(|arr| {
            arr.into_iter()
                .flatten()
                .filter_map(RawDevice::into_device)
                .collect()
        })
        .unwrap_or_default())
}

/// Decode `GET /me/player/queue` bytes directly into [`Song`] values.
pub fn decode_queue(bytes: &[u8]) -> Result<Vec<Song>, serde_json::Error> {
    let resp: RawQueueResponse = serde_json::from_slice(bytes)?;
    Ok(resp.queue.map(|list| list.0).unwrap_or_default())
}

/// Decode `GET /me/player` bytes directly into `(PlayerState, Option<Device>)`.
pub fn decode_playback_state(
    bytes: &[u8],
) -> Result<(PlayerState, Option<Device>), serde_json::Error> {
    let raw: RawPlaybackState = serde_json::from_slice(bytes)?;
    let device = raw.device.and_then(RawDevice::into_device);
    let volume = device.as_ref().map(|d| d.volume).unwrap_or(0);
    let repeat = raw
        .repeat_state
        .as_ref()
        .map(BorrowedStr::as_str)
        .and_then(RepeatMode::parse)
        .unwrap_or_default();
    let song = raw.item.and_then(RawTrackCandidate::into_song);

    Ok((
        PlayerState {
            playing: raw.is_playing.unwrap_or(false),
            song,
            position_ms: raw.progress_ms.unwrap_or(0),
            volume,
            shuffle: raw.shuffle_state.unwrap_or(false),
            repeat,
        },
        device,
    ))
}

// ---------------------------------------------------------------------------
// Compatibility helpers for callers holding a `serde_json::Value`
// ---------------------------------------------------------------------------

/// Parse a track JSON object into [`Song`]. Returns `None` for null, non-track,
/// or malformed entries (such as local/missing-ID items).
pub fn parse_track(value: &Value) -> Option<Song> {
    let obj = value.as_object()?;
    if let Some(kind) = obj.get("type").and_then(Value::as_str) {
        if kind != "track" {
            return None;
        }
    }
    let raw_id = obj
        .get("id")
        .and_then(Value::as_str)
        .or_else(|| obj.get("uri").and_then(Value::as_str))?;
    if raw_id.is_empty() {
        return None;
    }
    let title = obj.get("name").and_then(Value::as_str)?.to_string();

    let mut artist = String::new();
    if let Some(arr) = obj.get("artists").and_then(Value::as_array) {
        for item in arr {
            if let Some(name) = item.get("name").and_then(Value::as_str) {
                if name.is_empty() {
                    continue;
                }
                if !artist.is_empty() {
                    artist.push_str(", ");
                }
                artist.push_str(name);
            }
        }
    }

    let album_obj = obj.get("album").and_then(Value::as_object);
    let album = album_obj
        .and_then(|a| a.get("name"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    // Pick the last image (smallest thumbnail), matching mac/Player.swift.
    let cover = album_obj
        .and_then(|a| a.get("images"))
        .and_then(Value::as_array)
        .and_then(|imgs| imgs.last())
        .and_then(|img| img.get("url"))
        .and_then(Value::as_str)
        .map(ToOwned::to_owned);

    let seconds = obj
        .get("duration_ms")
        .and_then(Value::as_u64)
        .map(|ms| u32::try_from(ms / 1000).unwrap_or(u32::MAX))
        .unwrap_or(0);

    Some(Song {
        id: Song::bare_id(raw_id).to_string(),
        title,
        artist,
        album,
        seconds,
        cover,
    })
}

/// Extract a track from a wrapper entry supporting both Feb 2026 (`item`) and legacy (`track`).
pub fn parse_wrapped_track(entry: &Value) -> Option<Song> {
    let inner = entry
        .get("item")
        .filter(|v| !v.is_null())
        .or_else(|| entry.get("track"))?;
    parse_track(inner)
}

/// Parse a playlist summary JSON object into [`Song`] (`artist` holds `owner.display_name`).
pub fn parse_playlist(value: &Value) -> Option<Song> {
    let obj = value.as_object()?;
    let raw_id = obj
        .get("id")
        .and_then(Value::as_str)
        .or_else(|| obj.get("uri").and_then(Value::as_str))?;
    if raw_id.is_empty() {
        return None;
    }
    let title = obj.get("name").and_then(Value::as_str)?.to_string();
    let owner = obj
        .get("owner")
        .and_then(|o| o.get("display_name"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    let cover = obj
        .get("images")
        .and_then(Value::as_array)
        .and_then(|imgs| imgs.last())
        .and_then(|img| img.get("url"))
        .and_then(Value::as_str)
        .map(ToOwned::to_owned);

    Some(Song {
        id: Song::bare_id(raw_id).to_string(),
        title,
        artist: owner,
        album: String::new(),
        seconds: 0,
        cover,
    })
}

/// Parse a Spotify Connect device entry into [`Device`].
pub fn parse_device(value: &Value) -> Option<Device> {
    let obj = value.as_object()?;
    let id = obj.get("id").and_then(Value::as_str)?.to_string();
    let name = obj
        .get("name")
        .and_then(Value::as_str)
        .unwrap_or("Spotify")
        .to_string();
    let volume = obj
        .get("volume_percent")
        .and_then(Value::as_u64)
        .unwrap_or(0)
        .min(100) as u8;
    let is_active = obj
        .get("is_active")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let is_restricted = obj
        .get("is_restricted")
        .and_then(Value::as_bool)
        .unwrap_or(false);

    Some(Device {
        id,
        name,
        volume,
        is_active,
        is_restricted,
    })
}

/// Parse `GET /me/player` JSON into [`PlayerState`] and optional active [`Device`].
pub fn parse_playback_state(value: &Value) -> (PlayerState, Option<Device>) {
    let device = value.get("device").and_then(parse_device);
    let volume = device.as_ref().map(|d| d.volume).unwrap_or(0);
    let playing = value
        .get("is_playing")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let position_ms = value
        .get("progress_ms")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let shuffle = value
        .get("shuffle_state")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let repeat = value
        .get("repeat_state")
        .and_then(Value::as_str)
        .and_then(RepeatMode::parse)
        .unwrap_or_default();
    let song = value.get("item").and_then(parse_track);

    (
        PlayerState {
            playing,
            song,
            position_ms,
            volume,
            shuffle,
            repeat,
        },
        device,
    )
}

/// De-duplicate songs by exact title, preserving the first (most recent) occurrence.
pub fn dedup_by_title(songs: Vec<Song>) -> Vec<Song> {
    let mut seen = HashSet::with_capacity(songs.len());
    let mut out = Vec::with_capacity(songs.len());
    for song in songs {
        if seen.insert(song.title.clone()) {
            out.push(song);
        }
    }
    out
}

/// Extract a human-readable error message from a Spotify JSON error response body.
pub fn extract_error_message(body: &str) -> String {
    if let Ok(env) = serde_json::from_str::<RawErrorEnvelope>(body) {
        if let Some(RawErrorField::Object(obj)) = &env.error {
            if let Some(msg) = &obj.message {
                return msg.clone();
            }
        }
        if let Some(desc) = env.error_description {
            return desc;
        }
        if let Some(RawErrorField::Text(err)) = env.error {
            return err;
        }
    }
    let trimmed = body.trim();
    if trimmed.is_empty() {
        "empty error response".to_string()
    } else {
        trimmed.chars().take(240).collect()
    }
}

/// Zero-allocation ASCII case-insensitive substring check.
fn contains_ascii_icase(haystack: &str, needle_upper: &str) -> bool {
    let h = haystack.as_bytes();
    let n = needle_upper.as_bytes();
    if n.is_empty() {
        return true;
    }
    h.windows(n.len()).any(|win| win.eq_ignore_ascii_case(n))
}

/// Return true if a 429 response indicates `QUOTA_EXCEEDED` (must not retry automatically).
pub fn is_quota_exceeded(body: &str) -> bool {
    if let Ok(env) = serde_json::from_str::<RawErrorEnvelope>(body) {
        if let Some(RawErrorField::Object(obj)) = env.error {
            if obj
                .reason
                .as_deref()
                .is_some_and(|r| r.eq_ignore_ascii_case("QUOTA_EXCEEDED"))
            {
                return true;
            }
            if obj
                .message
                .as_deref()
                .is_some_and(|m| contains_ascii_icase(m, "QUOTA_EXCEEDED"))
            {
                return true;
            }
        }
    }
    contains_ascii_icase(body, "QUOTA_EXCEEDED")
}

/// Return true if an OAuth token error body signals `invalid_grant`.
pub fn is_invalid_grant(body: &str) -> bool {
    serde_json::from_str::<RawErrorEnvelope>(body)
        .ok()
        .and_then(|env| match env.error {
            Some(RawErrorField::Text(s)) => Some(s == "invalid_grant"),
            _ => None,
        })
        .unwrap_or(false)
}

/// Parse an HTTP `Retry-After` header (integer seconds or HTTP-date).
/// Overflowing integer values cap safely at 1 hour so clients fail fast instead of
/// retrying after 1 s or overflowing `Instant`.
pub fn parse_retry_after(header_value: Option<&str>) -> Duration {
    let Some(raw) = header_value.map(str::trim).filter(|s| !s.is_empty()) else {
        return Duration::from_secs(1);
    };
    if let Ok(secs) = raw.parse::<u64>() {
        return Duration::from_secs(secs);
    }
    if raw.bytes().all(|b| b.is_ascii_digit()) {
        return Duration::from_secs(3600);
    }
    if let Ok(target) = httpdate::parse_http_date(raw) {
        return target
            .duration_since(SystemTime::now())
            .unwrap_or(Duration::ZERO);
    }
    Duration::from_secs(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn borrowed_str_borrows_unescaped_and_owns_escaped() {
        let plain: BorrowedStr<'_> = serde_json::from_slice(br#""hello world""#).unwrap();
        assert!(matches!(plain.0, Cow::Borrowed("hello world")));

        let escaped: BorrowedStr<'_> = serde_json::from_slice(br#""caf\u00e9""#).unwrap();
        assert!(matches!(escaped.0, Cow::Owned(ref s) if s == "café"));
    }
}
