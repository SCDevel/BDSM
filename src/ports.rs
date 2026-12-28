//! Checks whether other players can reach the port used for hosting.
//!
//! A public STUN server is asked to send its answer to the hosting port instead
//! of the port that asked. The answer only arrives if the router lets it in,
//! which is what another player's game needs too.

use std::hash::{BuildHasher as _, Hasher as _, RandomState};
use std::io::{self, ErrorKind};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, ToSocketAddrs, UdpSocket};
use std::time::{Duration, Instant};

/// Public servers that can answer to another port.
pub const SERVERS: &[&str] = &[
    "stun.sipgate.net:3478",
    "stun.nextcloud.com:3478",
    "stun.freeswitch.org:3478",
];

/// How often lost packets are sent again, and how long to wait each time.
const ATTEMPTS: u32 = 3;
const WAIT: Duration = Duration::from_millis(700);

const BINDING_REQUEST: u16 = 0x0001;
const BINDING_RESPONSE: u16 = 0x0101;
const XOR_MAPPED_ADDRESS: u16 = 0x0020;
const RESPONSE_PORT: u16 = 0x0027;
const MAGIC_COOKIE: u32 = 0x2112_A442;
const HEADER_SIZE: usize = 20;

/// What the outside check found.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outside {
    /// An answer arrived at the hosting port. Contains the public address.
    Reachable(Ipv4Addr),
    /// The servers answered, but not at the hosting port.
    NotReached(Ipv4Addr),
    /// No server answered at all.
    NoServer,
}

/// Returns this computer's address on the local network. Sends nothing.
#[must_use]
pub fn local_address() -> Option<Ipv4Addr> {
    // Choosing a route needs a destination; this one is reserved for examples.
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect((Ipv4Addr::new(192, 0, 2, 1), 9)).ok()?;
    match socket.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

/// Checks whether the port is reachable from the internet.
///
/// # Errors
///
/// Returns an error if the port is in use, for example while hosting.
pub fn check(port: u16, servers: &[impl ToSocketAddrs]) -> io::Result<Outside> {
    let hosting = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, port))?;
    let asking = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
    let servers: Vec<_> = servers
        .iter()
        .filter_map(|server| server.to_socket_addrs().ok()?.find(|addr| addr.is_ipv4()))
        .collect();
    ask(&hosting, &asking, &servers)
}

/// Asks the servers to answer at `hosting`.
fn ask(hosting: &UdpSocket, asking: &UdpSocket, servers: &[SocketAddr]) -> io::Result<Outside> {
    let id = new_id();
    let Some(public) = exchange(asking, asking, &request(id, None), id, servers)? else {
        return Ok(Outside::NoServer);
    };
    let id = new_id();
    let redirected = request(id, Some(hosting.local_addr()?.port()));
    let answer = exchange(asking, hosting, &redirected, id, servers)?;
    Ok(if answer.is_some() {
        Outside::Reachable(*public.ip())
    } else {
        Outside::NotReached(*public.ip())
    })
}

/// Sends a request until its answer arrives at `receiver`.
fn exchange(
    sender: &UdpSocket,
    receiver: &UdpSocket,
    request: &[u8],
    id: [u8; 12],
    servers: &[SocketAddr],
) -> io::Result<Option<SocketAddrV4>> {
    let mut buffer = [0; 1500];
    for _ in 0..ATTEMPTS {
        for server in servers {
            // One unreachable server doesn't matter while another one answers.
            let _ = sender.send_to(request, server);
        }
        let end = Instant::now() + WAIT;
        while let Some(left) = end.checked_duration_since(Instant::now()) {
            receiver.set_read_timeout(Some(left.max(Duration::from_millis(1))))?;
            match receiver.recv_from(&mut buffer) {
                Ok((size, _)) => {
                    if let Some(address) = parse(&buffer[..size], id) {
                        return Ok(Some(address));
                    }
                }
                Err(error)
                    if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) =>
                {
                    break;
                }
                // Windows reports an unreachable server here.
                Err(error) if error.kind() == ErrorKind::ConnectionReset => {}
                Err(error) => return Err(error),
            }
        }
    }
    Ok(None)
}

fn request(id: [u8; 12], answer_to: Option<u16>) -> Vec<u8> {
    let mut message = Vec::with_capacity(HEADER_SIZE + 8);
    message.extend(BINDING_REQUEST.to_be_bytes());
    message.extend(if answer_to.is_some() { 8u16 } else { 0 }.to_be_bytes());
    message.extend(MAGIC_COOKIE.to_be_bytes());
    message.extend(id);
    if let Some(port) = answer_to {
        message.extend(RESPONSE_PORT.to_be_bytes());
        message.extend(4u16.to_be_bytes());
        message.extend(port.to_be_bytes());
        message.extend([0, 0]);
    }
    message
}

/// Returns the public address in an answer to the request with this ID.
fn parse(message: &[u8], id: [u8; 12]) -> Option<SocketAddrV4> {
    let number = |bytes: &[u8]| Some(u16::from_be_bytes(bytes.try_into().ok()?));
    let (header, mut attributes) = message.split_at_checked(HEADER_SIZE)?;
    if number(&header[..2])? != BINDING_RESPONSE
        || header[4..8] != MAGIC_COOKIE.to_be_bytes()
        || header[8..] != id
    {
        return None;
    }
    while let Some((start, rest)) = attributes.split_at_checked(4) {
        let size = usize::from(number(&start[2..])?);
        let value = rest.get(..size)?;
        if number(&start[..2])? == XOR_MAPPED_ADDRESS && size == 8 && value[1] == 1 {
            let ip = u32::from_be_bytes(value[4..].try_into().ok()?) ^ MAGIC_COOKIE;
            let port = number(&value[2..4])? ^ (MAGIC_COOKIE >> 16) as u16;
            return Some(SocketAddrV4::new(Ipv4Addr::from_bits(ip), port));
        }
        attributes = rest.get(size.next_multiple_of(4)..)?;
    }
    None
}

/// Returns an ID others can't guess, so only a real answer counts.
fn new_id() -> [u8; 12] {
    let random = || RandomState::new().build_hasher().finish().to_be_bytes();
    let mut id = [0; 12];
    id[..8].copy_from_slice(&random());
    id[8..].copy_from_slice(&random()[..4]);
    id
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Starts a small STUN server that may ignore `RESPONSE-PORT`.
    fn server(redirects: bool) -> SocketAddr {
        let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let address = socket.local_addr().unwrap();
        std::thread::spawn(move || {
            let mut buffer = [0; 100];
            while let Ok((size, mut from)) = socket.recv_from(&mut buffer) {
                let mut answer = BINDING_RESPONSE.to_be_bytes().to_vec();
                answer.extend(20u16.to_be_bytes());
                answer.extend(&buffer[4..HEADER_SIZE]);
                // An unknown attribute with padding comes first.
                answer.extend([0x80, 0x22, 0, 3, b'a', b'b', b'c', 0]);
                answer.extend([0, 0x20, 0, 8, 0, 1, 0x21, 0x12]);
                let ip = Ipv4Addr::new(203, 0, 113, 5).to_bits() ^ MAGIC_COOKIE;
                answer.extend(ip.to_be_bytes());
                if redirects && size > HEADER_SIZE {
                    from.set_port(u16::from_be_bytes([buffer[24], buffer[25]]));
                }
                socket.send_to(&answer, from).unwrap();
            }
        });
        address
    }

    /// Like `check`, but the ports are only open on this computer's own address.
    /// On Windows, another test could otherwise get the same port there, and
    /// with it the answers.
    fn check_locally(server: SocketAddr) -> Outside {
        let open = || UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        ask(&open(), &open(), &[server]).unwrap()
    }

    const PUBLIC: Ipv4Addr = Ipv4Addr::new(203, 0, 113, 5);

    #[test]
    fn answer_at_the_hosting_port_means_reachable() {
        let result = check_locally(server(true));
        assert_eq!(result, Outside::Reachable(PUBLIC));
    }

    #[test]
    fn answer_at_the_asking_port_does_not_count() {
        let result = check_locally(server(false));
        assert_eq!(result, Outside::NotReached(PUBLIC));
    }

    #[test]
    fn silent_server_is_told_apart_from_a_closed_port() {
        let silent = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let result = check_locally(silent.local_addr().unwrap());
        assert_eq!(result, Outside::NoServer);
    }

    #[test]
    fn port_in_use_is_an_error() {
        let used = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).unwrap();
        let port = used.local_addr().unwrap().port();
        let error = check(port, &[server(true)]).unwrap_err();
        assert_eq!(error.kind(), ErrorKind::AddrInUse);
    }

    #[test]
    fn foreign_and_damaged_answers_are_ignored() {
        let id = [7; 12];
        let mut answer = request(id, None);
        assert_eq!(parse(&answer, id), None);
        answer[0] = 1;
        answer.extend([0, 0x20, 0, 8, 0, 1]);
        for end in 0..answer.len() {
            assert_eq!(parse(&answer[..end], id), None);
        }
    }

    /// Needs the internet: `cargo test -- --ignored public_servers_answer`.
    #[test]
    #[ignore = "asks public servers"]
    fn public_servers_answer() {
        let open = || UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).unwrap();
        let port = open().local_addr().unwrap().port();
        assert_ne!(check(port, SERVERS).unwrap(), Outside::NoServer);
    }
}
