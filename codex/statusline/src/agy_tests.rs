use std::path::PathBuf;

use rusqlite::{Connection, params};
use tempfile::TempDir;

use super::read_metrics;

// AGY 1.5.18 sample, retaining only 40 output tokens (35 thinking + 5 response)
// and the native first-token and streaming durations. Prompts and IDs are omitted.
const REQUEST: &[u8] = &[
    0x0a, 0x19, 0x22, 0x06, 0x18, 0x28, 0x48, 0x23, 0x50, 0x05, 0x5a, 0x08, 0x08, 0x03, 0x10, 0xec,
    0x8c, 0xb3, 0xc5, 0x03, 0x62, 0x05, 0x10, 0xfe, 0xd0, 0xd3, 0x38,
];

fn database() -> (TempDir, PathBuf, Connection) {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("conversation.db");
    let connection = Connection::open(&path).unwrap();
    connection
        .execute_batch(
            "PRAGMA journal_mode = WAL;
         CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB, size INTEGER DEFAULT 0);",
        )
        .unwrap();
    (directory, path, connection)
}

fn insert(connection: &Connection, index: u64, bytes: &[u8]) {
    connection
        .execute(
            "INSERT INTO gen_metadata (idx, data) VALUES (?, ?)",
            params![index, bytes],
        )
        .unwrap();
}

#[test]
fn reads_native_request_tokens_and_durations() {
    let (_directory, path, connection) = database();
    insert(&connection, 42, REQUEST);
    let metrics = read_metrics(&path)
        .unwrap()
        .expect("AGY request metrics missing");
    assert_eq!(metrics.output_tokens, 40);
    assert_eq!(metrics.ttft_ms, Some(3_950));
    assert_eq!(metrics.elapsed_ns, 4_069_657_834);
}

#[test]
fn keeps_latest_complete_model_request() {
    let (_directory, path, connection) = database();
    insert(&connection, 0, REQUEST);
    let mut latest = REQUEST.to_vec();
    latest[5] = 80;
    latest[7] = 75;
    insert(&connection, 17, &latest);
    insert(&connection, 18, &[0x0a, 0x00]);
    insert(&connection, 19, &[0x1a, 0x00]);
    let metrics = read_metrics(&path)
        .unwrap()
        .expect("completed request missing");
    assert_eq!(metrics.output_tokens, 80);
    assert_eq!(metrics.elapsed_ns, 4_069_657_834);
}

#[test]
fn reads_while_the_conversation_writer_is_active() {
    let (_directory, path, connection) = database();
    insert(&connection, 0, REQUEST);
    connection.execute_batch("BEGIN IMMEDIATE").unwrap();
    insert(&connection, 1, &[0x0a, 0x00]);
    assert_eq!(read_metrics(&path).unwrap().unwrap().output_tokens, 40);
    connection.execute_batch("ROLLBACK").unwrap();
}

#[test]
fn reads_after_the_conversation_writer_exits() {
    let (_directory, path, connection) = database();
    insert(&connection, 0, REQUEST);
    drop(connection);
    assert_eq!(read_metrics(&path).unwrap().unwrap().output_tokens, 40);
}

#[test]
fn missing_database_stays_absent() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("not-created.db");
    assert!(read_metrics(&path).unwrap().is_none());
    assert!(!path.exists());
}

#[test]
fn reports_invalid_request_metadata() {
    let (_directory, path, connection) = database();
    insert(&connection, 0, &[0xff]);
    assert!(read_metrics(&path).is_err());
}
