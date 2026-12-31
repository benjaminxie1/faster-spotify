//! Error types for the Spotify Web API and PKCE sign-in client.

use std::time::Duration;

use thiserror::Error;

/// Errors returned by [`crate::SpotifyClient`] and authentication helpers.
#[derive(Debug, Error)]
pub enum ApiError {
    #[error("invalid client configuration: {0}")]
    InvalidConfig(String),

    #[error("invalid input: {0}")]
    InvalidInput(String),

    #[error("sign-in required: {0}")]
    AuthRequired(String),

    #[error("sign-in failed: {0}")]
    PkceError(String),

    #[error("{0}")]
    QuotaExceeded(String),

    #[error("rate limited by Spotify (retry after {retry_after:?}): {message}")]
    RateLimited {
        retry_after: Duration,
        message: String,
    },

    #[error("request timed out")]
    Timeout,

    #[error("network error: {0}")]
    Http(String),

    #[error("Spotify API error ({status}): {message}")]
    Api { status: u16, message: String },

    #[error("unexpected response from Spotify: {0}")]
    Decode(String),

    #[error("token storage error: {0}")]
    Store(String),

    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
}

impl From<reqwest::Error> for ApiError {
    fn from(err: reqwest::Error) -> Self {
        if err.is_timeout() {
            Self::Timeout
        } else {
            Self::Http(err.to_string())
        }
    }
}
