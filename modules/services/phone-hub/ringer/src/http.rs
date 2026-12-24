//! A minimal HTTP client. HTTP/1.0, so that a server does not send its answer in chunks.

use std::io::{BufRead, BufReader, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::time::Duration;

/// Limit for connecting and for each answer.
const TIMEOUT: Duration = Duration::from_secs(5);

/// Sends `json` and returns the status. An error means that no answer came.
pub fn post(address: &str, path: &str, token: &str, json: &str) -> Result<u16, String> {
    let head = format!(
        "POST {path} HTTP/1.0\r\nHost: {address}\r\nAuthorization: Bearer {token}\r\n\
         Content-Type: application/json\r\nContent-Length: {}\r\n\r\n",
        json.len()
    );
    status(&mut send(address, &(head + json), TIMEOUT)?)
}

/// Opens an answer without an end; it fails after `silence` without a byte.
pub fn stream(address: &str, path: &str, token: &str, silence: Duration) -> Result<impl BufRead, String> {
    let request = format!("GET {path} HTTP/1.0\r\nHost: {address}\r\nAuthorization: Bearer {token}\r\n\r\n");
    let mut answer = send(address, &request, silence)?;
    let status = status(&mut answer)?;
    if status != 200 {
        return Err(format!("status {status}"));
    }
    // The headers end with an empty line.
    loop {
        let mut line = String::new();
        match answer.read_line(&mut line).map_err(|e| e.to_string())? {
            0 => return Err("the answer ended early".into()),
            _ if line.trim_end().is_empty() => return Ok(answer),
            _ => {}
        }
    }
}

fn send(address: &str, request: &str, read_limit: Duration) -> Result<BufReader<TcpStream>, String> {
    let text = |e: std::io::Error| e.to_string();
    let target = address.to_socket_addrs().map_err(text)?.next().ok_or_else(|| format!("{address} does not resolve"))?;
    let mut stream = TcpStream::connect_timeout(&target, TIMEOUT).map_err(text)?;
    stream.set_write_timeout(Some(TIMEOUT)).map_err(text)?;
    stream.set_read_timeout(Some(read_limit)).map_err(text)?;
    stream.write_all(request.as_bytes()).map_err(text)?;
    Ok(BufReader::new(stream))
}

fn status(answer: &mut impl BufRead) -> Result<u16, String> {
    let mut line = String::new();
    answer.read_line(&mut line).map_err(|e| e.to_string())?;
    line.split_whitespace().nth(1).and_then(|code| code.parse().ok()).ok_or_else(|| format!("unexpected answer {line:?}"))
}

#[cfg(test)]
mod tests {
    use std::io::Read;
    use std::net::TcpListener;
    use std::thread;

    use super::*;

    /// Answers one request with `answer`; the handle gives back what was sent.
    fn server(answer: &'static str) -> (String, thread::JoinHandle<String>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap().to_string();
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut got = vec![0; 4096];
            let length = stream.read(&mut got).unwrap();
            stream.write_all(answer.as_bytes()).unwrap();
            String::from_utf8_lossy(&got[..length]).into_owned()
        });
        (address, handle)
    }

    #[test]
    fn a_ring_carries_the_token_and_the_length_in_bytes() {
        let (address, got) = server("HTTP/1.1 204 No Content\r\n\r\n");
        assert_eq!(post(&address, "/ring", "t", "\"é\""), Ok(204));
        let got = got.join().unwrap();
        assert!(got.starts_with("POST /ring HTTP/1.0\r\n") && got.contains("Authorization: Bearer t\r\n"), "{got}");
        assert!(got.ends_with("Content-Length: 4\r\n\r\n\"é\""), "{got}");
    }

    #[test]
    fn a_stream_starts_after_the_headers() {
        let (address, _) = server("HTTP/1.0 200 OK\r\nContent-Type: x\r\n\r\none\ntwo\n");
        let lines: Vec<String> = stream(&address, "/x", "t", TIMEOUT).unwrap().lines().map(Result::unwrap).collect();
        assert_eq!(lines, ["one", "two"]);
        let (address, _) = server("HTTP/1.0 403 Forbidden\r\n\r\n");
        assert_eq!(stream(&address, "/x", "t", TIMEOUT).err().as_deref(), Some("status 403"));
    }

    #[test]
    fn a_closed_connection_is_an_error() {
        let (address, _) = server("");
        assert!(post(&address, "/ring", "t", "{}").is_err());
    }
}
