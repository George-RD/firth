#![allow(dead_code)]
mod endless;
#[test]
fn dump() {
    let Ok(to) = std::env::var("DUMP") else { return };
    for (name, words) in endless::programs() {
        let scratch = endless::Scratch::new("dump");
        let image = std::fs::read(scratch.image(&words)).unwrap();
        let mut file = b"firth program 1\nmain\n".to_vec();
        file.extend(image);
        std::fs::write(std::path::Path::new(&to).join(name.replace(' ', "-")), file).unwrap();
    }
}
