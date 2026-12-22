// The JSON form of a scripted world, the one `worldJson` and
// `decodeWorldJson` (`src/agent/Firth/Agent/WorldJson.lean`) write and read:
//
// {"stdin": "a b\nc", "args": ["-l"],
//  "files": [{"name": "in.txt", "contents": "x\n"},
//            {"name": "ro.txt", "contents": "y", "writable": false},
//            {"name": "secret", "unreadable": true}],
//  "stdout": "", "stderr": ""}
//
// A byte string is a portable text (`adapter_text`). Every member is required
// but `writable`, which is `true` when left out; a file has exactly one of
// `contents` and `"unreadable": true`; and `files` is in strictly increasing
// bytewise order of its names.

/// Reads a world's state, refusing anything `world_state_json` would not
/// write for some state.
fn decode_world_state(value: &Json, context: &str) -> Result<WorldState, AdapterError> {
    object(
        value,
        context,
        &["stdin", "args", "files", "stdout", "stderr"],
    )?;
    let text = |name: &str| adapter_text(member(value, context, name)?, context);
    let refuse = |detail: &str| AdapterError::field("invalid-request", context, detail);
    let args = array(member(value, context, "args")?, context)?
        .iter()
        .map(|argument| adapter_text(argument, context))
        .collect::<Result<_, _>>()?;
    let mut files = alloc::collections::BTreeMap::new();
    for file in array(member(value, context, "files")?, context)? {
        let (name, entry) = decode_file_entry(file, context)?;
        if files
            .last_key_value()
            .is_some_and(|(last, _)| *last >= name)
        {
            return Err(refuse(
                "file names must be in strictly increasing bytewise order",
            ));
        }
        files.insert(name, entry);
    }
    Ok(WorldState {
        stdin: text("stdin")?,
        args,
        files,
        stdout: text("stdout")?,
        stderr: text("stderr")?,
    })
}

fn decode_file_entry(value: &Json, context: &str) -> Result<(Vec<u8>, FileEntry), AdapterError> {
    let refuse = |detail: &str| AdapterError::field("invalid-request", context, detail);
    let mut members = vec!["name"];
    for optional in ["contents", "unreadable", "writable"] {
        if value.member(optional).is_some() {
            members.push(optional);
        }
    }
    object(value, context, &members)?;
    let name = adapter_text(member(value, context, "name")?, context)?;
    if !valid_file_name(&name) {
        return Err(refuse("a file name is not empty and holds no zero byte"));
    }
    let contents = match (value.member("contents"), value.member("unreadable")) {
        (Some(contents), None) => Some(adapter_text(contents, context)?),
        (None, Some(Json::Bool(true))) => None,
        _ => {
            return Err(refuse(
                "expected exactly one of contents and \"unreadable\": true",
            ));
        }
    };
    let writable = match value.member("writable") {
        None => true,
        Some(Json::Bool(writable)) => *writable,
        Some(_) => return Err(refuse("expected boolean")),
    };
    Ok((name, FileEntry { contents, writable }))
}

/// The JSON form of a world's state.
fn world_state_json(state: &WorldState) -> Json {
    let files = state
        .files
        .iter()
        .map(|(name, entry)| {
            let mut members = vec![
                (String::from("name"), text_json(name)),
                match &entry.contents {
                    Some(contents) => (String::from("contents"), text_json(contents)),
                    None => (String::from("unreadable"), Json::Bool(true)),
                },
            ];
            if !entry.writable {
                members.push((String::from("writable"), Json::Bool(false)));
            }
            Json::Object(members)
        })
        .collect();
    Json::Object(vec![
        (String::from("stdin"), text_json(&state.stdin)),
        (
            String::from("args"),
            Json::Array(state.args.iter().map(|bytes| text_json(bytes)).collect()),
        ),
        (String::from("files"), Json::Array(files)),
        (String::from("stdout"), text_json(&state.stdout)),
        (String::from("stderr"), text_json(&state.stderr)),
    ])
}
