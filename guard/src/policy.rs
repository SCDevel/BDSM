//! Rules deciding which hosts the game may contact.

use std::fmt;
use std::net::IpAddr;
use std::str::FromStr;

/// Steam domains that are always allowed, including their subdomains.
const STEAM_DOMAINS: &[&str] = &[
    "steampowered.com",
    "steamcommunity.com",
    "steamserver.net",
    "steamcontent.com",
    "steamstatic.com",
    "steamusercontent.com",
];

/// Domains that can never be allowed, including their subdomains.
const FORBIDDEN_DOMAINS: &[&str] = &[
    "epicgames.com",
    "epicgames.dev",
    "unrealengine.com",
    "gameanalytics.com",
];

/// Reasons a configured host is rejected.
#[derive(Debug, Clone, PartialEq, Eq)]
#[non_exhaustive]
pub enum HostRuleError {
    /// The text is not a domain such as `example.com`.
    NotADomain(String),
    /// The domain would open access to official game services or analytics.
    Forbidden(String),
}

impl fmt::Display for HostRuleError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotADomain(host) => {
                write!(f, "`{host}` is not a domain name such as example.com")
            }
            Self::Forbidden(host) => {
                write!(
                    f,
                    "`{host}` covers official game services and can't be allowed"
                )
            }
        }
    }
}

impl std::error::Error for HostRuleError {}

/// A validated domain that is allowed together with its subdomains.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HostRule(String);

impl HostRule {
    /// Returns the normalized domain.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl FromStr for HostRule {
    type Err = HostRuleError;

    fn from_str(text: &str) -> Result<Self, Self::Err> {
        let domain = normalize(text);
        let labels_ok = domain.split('.').all(|label| {
            !label.is_empty()
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        });
        if !labels_ok || !domain.contains('.') || domain.parse::<IpAddr>().is_ok() {
            return Err(HostRuleError::NotADomain(text.to_owned()));
        }
        let forbidden = FORBIDDEN_DOMAINS
            .iter()
            .any(|bad| is_within(&domain, bad) || is_within(bad, &domain));
        if forbidden {
            return Err(HostRuleError::Forbidden(text.to_owned()));
        }
        Ok(Self(domain))
    }
}

/// The full set of rules for one game run.
#[derive(Debug, Clone, Default)]
pub struct HostPolicy {
    extra: Vec<HostRule>,
}

impl HostPolicy {
    /// Creates a policy that allows Steam and the given extra hosts.
    #[must_use]
    pub fn new(extra: Vec<HostRule>) -> Self {
        Self { extra }
    }

    /// Parses the `;`-separated list the launcher passes to the guard.
    ///
    /// # Errors
    ///
    /// Returns [`HostRuleError`] for the first entry that is not allowed.
    pub fn from_list(list: &str) -> Result<Self, HostRuleError> {
        list.split(';')
            .filter(|entry| !entry.trim().is_empty())
            .map(str::parse)
            .collect::<Result<Vec<_>, _>>()
            .map(Self::new)
    }

    /// Returns whether the game may look up `host`.
    ///
    /// Plain addresses pass because looking them up contacts nobody, and joining
    /// a player by IP needs it. See [`is_plain_address`] for what follows.
    #[must_use]
    pub fn allows(&self, host: &str) -> bool {
        let host = normalize(host);
        if FORBIDDEN_DOMAINS.iter().any(|bad| is_within(&host, bad)) {
            return false;
        }
        host == "localhost"
            || is_plain_address(&host)
            || STEAM_DOMAINS.iter().any(|domain| is_within(&host, domain))
            || self
                .extra
                .iter()
                .any(|rule| is_within(&host, rule.as_str()))
    }
}

/// Returns whether `host` is an IP address instead of a name.
///
/// Looking one up must never allow TCP to it: the address did not come from an
/// allowed name, so it could be any server.
#[must_use]
pub fn is_plain_address(host: &str) -> bool {
    normalize(host).parse::<IpAddr>().is_ok()
}

fn normalize(host: &str) -> String {
    host.trim().trim_end_matches('.').to_ascii_lowercase()
}

/// Returns whether `host` is `domain` or one of its subdomains.
fn is_within(host: &str, domain: &str) -> bool {
    host.strip_suffix(domain)
        .is_some_and(|rest| rest.is_empty() || rest.ends_with('.'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steam_and_its_subdomains_are_allowed() {
        let policy = HostPolicy::default();
        assert!(policy.allows("steamcommunity.com"));
        assert!(policy.allows("API.SteamPowered.com."));
    }

    #[test]
    fn unlisted_hosts_are_blocked() {
        let policy = HostPolicy::default();
        assert!(!policy.allows("example.com"));
        assert!(!policy.allows("api.ipify.org"));
        assert!(!policy.allows(""));
    }

    #[test]
    fn lookalike_domains_do_not_match() {
        let policy = HostPolicy::default();
        assert!(!policy.allows("notsteampowered.com"));
        assert!(!policy.allows("steampowered.com.example.net"));
    }

    #[test]
    fn listed_hosts_are_allowed_with_subdomains() {
        let policy = HostPolicy::from_list("example.com; mods.test.org ;").unwrap();
        assert!(policy.allows("example.com"));
        assert!(policy.allows("cdn.example.com"));
        assert!(policy.allows("mods.test.org"));
        assert!(!policy.allows("test.org"));
    }

    #[test]
    fn epic_and_analytics_can_never_be_listed() {
        for host in [
            "epicgames.com",
            "api.epicgames.dev",
            "EPICGAMES.DEV.",
            "gameanalytics.com",
            "api.gameanalytics.com",
        ] {
            let result = host.parse::<HostRule>();
            assert!(matches!(result, Err(HostRuleError::Forbidden(_))), "{host}");
        }
    }

    #[test]
    fn malformed_rules_are_rejected() {
        for host in [
            "",
            "com",
            "*.example.com",
            "https://example.com",
            "a..b",
            "1.2.3.4",
            "-a.com",
        ] {
            let result = host.parse::<HostRule>();
            assert!(
                matches!(result, Err(HostRuleError::NotADomain(_))),
                "{host}"
            );
        }
    }
}
