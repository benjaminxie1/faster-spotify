//! Shared domain types agreed on by packages A (`webapi`), B (`player`),
//! C (`app`), and D (`packaging`).
//!
//! Keep this crate platform-independent and dependency-light so Linux and
//! Windows builds can share it directly.

use serde::{Deserialize, Serialize};

/// A track, or a playlist summary row when browsing playlists.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Song {
    /// Bare Spotify ID (for example `"4uLU6hMCjMI75M1A2tKUQC"`), not a full URI.
    pub id: String,
    pub title: String,
    /// Comma-separated artist names, or owner display name for playlists.
    pub artist: String,
    pub album: String,
    /// Duration in whole seconds (0 for playlist summary rows).
    pub seconds: u32,
    /// Cover artwork URL, if present.
    pub cover: Option<String>,
}

impl Song {
    /// Extract the bare Spotify ID from either a bare ID or a `spotify:<type>:<id>` URI.
    pub fn bare_id(id_or_uri: &str) -> &str {
        id_or_uri.rsplit(':').next().unwrap_or(id_or_uri)
    }

    /// Format duration as `m:ss`, matching the Mac app's display.
    pub fn format_duration(&self) -> String {
        format!("{}:{:02}", self.seconds / 60, self.seconds % 60)
    }
}

/// Repeat mode matching both the Spotify Web API and Soloist WebSocket API.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RepeatMode {
    #[default]
    Off,
    Context,
    Track,
}

impl RepeatMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Off => "off",
            Self::Context => "context",
            Self::Track => "track",
        }
    }

    /// Parse `"off"`, `"context"`, or `"track"`; defaults to `None` for unknown values.
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "off" => Some(Self::Off),
            "context" => Some(Self::Context),
            "track" => Some(Self::Track),
            _ => None,
        }
    }
}

/// Current playback state reported by either Soloist or the Web API.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct PlayerState {
    pub playing: bool,
    pub song: Option<Song>,
    pub position_ms: u64,
    /// Volume percentage in `0..=100`.
    pub volume: u8,
    pub shuffle: bool,
    pub repeat: RepeatMode,
}

/// A Spotify Connect output device.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Device {
    pub id: String,
    pub name: String,
    /// Volume percentage in `0..=100`.
    pub volume: u8,
    pub is_active: bool,
    pub is_restricted: bool,
}

/// Playback commands shared between the UI, player controller, and Web API client.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "command", content = "value", rename_all = "snake_case")]
pub enum Command {
    Play,
    Pause,
    Toggle,
    Next,
    Previous,
    /// Start a single track (bare ID or `spotify:track:` URI).
    PlayTrack(String),
    /// Start a run of tracks (bare IDs or `spotify:track:` URIs).
    PlayTracks(Vec<String>),
    /// Start a playlist context (bare ID or `spotify:playlist:` URI).
    PlayPlaylist(String),
    Seek {
        position_ms: u64,
    },
    SetVolume(u8),
    SetShuffle(bool),
    SetRepeat(RepeatMode),
    AddToQueue(String),
    Activate,
    SelectDevice(String),
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn song_bare_id_and_duration() {
        assert_eq!(Song::bare_id("abc123"), "abc123");
        assert_eq!(Song::bare_id("spotify:track:abc123"), "abc123");
        assert_eq!(Song::bare_id("spotify:playlist:pl1"), "pl1");

        let song = Song {
            id: "abc".into(),
            title: "Song".into(),
            artist: "Artist".into(),
            album: "Album".into(),
            seconds: 210,
            cover: Some("https://i.scdn.co/d".into()),
        };
        assert_eq!(song.format_duration(), "3:30");

        let zero_pad = Song {
            seconds: 65,
            ..Default::default()
        };
        assert_eq!(zero_pad.format_duration(), "1:05");
    }

    #[test]
    fn repeat_mode_roundtrip() {
        for (mode, wire) in [
            (RepeatMode::Off, "off"),
            (RepeatMode::Context, "context"),
            (RepeatMode::Track, "track"),
        ] {
            assert_eq!(mode.as_str(), wire);
            assert_eq!(RepeatMode::parse(wire), Some(mode));
            let json = serde_json::to_string(&mode).unwrap();
            assert_eq!(json, format!("\"{wire}\""));
            let back: RepeatMode = serde_json::from_str(&json).unwrap();
            assert_eq!(back, mode);
        }
        assert_eq!(RepeatMode::parse("invalid"), None);
    }

    #[test]
    fn player_state_and_command_serde_roundtrip() {
        let state = PlayerState {
            playing: true,
            song: Some(Song {
                id: "track1".into(),
                title: "東京 / 서울 / أغنية 🎵".into(),
                artist: "Artist A, Artist B".into(),
                album: "Album".into(),
                seconds: 185,
                cover: None,
            }),
            position_ms: 42_000,
            volume: 70,
            shuffle: true,
            repeat: RepeatMode::Context,
        };
        let encoded = serde_json::to_string(&state).unwrap();
        let decoded: PlayerState = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, state);

        let commands = vec![
            Command::Play,
            Command::Pause,
            Command::Toggle,
            Command::Next,
            Command::Previous,
            Command::PlayTrack("abc".into()),
            Command::PlayTracks(vec!["a".into(), "b".into()]),
            Command::PlayPlaylist("pl1".into()),
            Command::Seek {
                position_ms: 90_000,
            },
            Command::SetVolume(33),
            Command::SetShuffle(true),
            Command::SetRepeat(RepeatMode::Track),
            Command::AddToQueue("q1".into()),
            Command::Activate,
            Command::SelectDevice("dev1".into()),
        ];
        for cmd in commands {
            let json = serde_json::to_string(&cmd).unwrap();
            let back: Command = serde_json::from_str(&json).unwrap();
            assert_eq!(back, cmd);
        }
    }
}
