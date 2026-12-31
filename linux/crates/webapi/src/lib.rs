//! Spotify Web API data and PKCE sign-in client.

pub mod auth;
pub mod client;
pub mod error;
pub mod parse;
pub mod platform;

pub use auth::{
    build_auth_challenge, code_challenge_s256, constant_time_eq, generate_code_verifier,
    generate_state, parse_callback_request, validate_redirect_uri, AuthChallenge, FileTokenStore,
    LoopbackCallback, LoopbackListener, MemoryTokenStore, TokenStore, Tokens, SCOPES,
};
pub use client::{
    ClientConfig, Page, RemotePlaybackState, SpotifyClient, DEFAULT_API_BASE_URL,
    DEFAULT_AUTH_BASE_URL,
};
pub use error::ApiError;
pub use needle_model::{Command, Device, PlayerState, RepeatMode, Song};
