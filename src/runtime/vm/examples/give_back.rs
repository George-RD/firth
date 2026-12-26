//! NOT TO BE MERGED. What it costs to give a long block back: at once, by `realloc` in
//! pieces of 256 KiB, and on macOS by its pages. Nanoseconds.
use std::hint::black_box;
use std::time::Instant;

const MIB: usize = 1 << 20;
const PIECE: usize = 1 << 18;
const ROUNDS: usize = 5;

fn time(work: impl FnOnce()) -> u64 {
    let clock = Instant::now();
    work();
    clock.elapsed().as_nanos() as u64
}

fn block(size: usize) -> Vec<u8> {
    black_box(vec![1u8; size])
}

/// The fastest of the rounds at each place, and then the three longest places.
fn longest(rounds: &[Vec<u64>], size: usize) -> Vec<(u64, usize)> {
    let mut places: Vec<_> = (0..rounds[0].len())
        .map(|at| {
            let least = rounds.iter().filter_map(|round| round.get(at)).min();
            (
                least.copied().unwrap_or(0),
                size.saturating_sub(at * PIECE) >> 10,
            )
        })
        .collect();
    places.sort_unstable_by(|one, other| other.cmp(one));
    places.truncate(3);
    places
}

fn main() {
    println!(
        "(nanoseconds, KiB left before): the fastest of {ROUNDS} at each place, the 3 longest"
    );
    for mib in [
        1, 2, 4, 6, 8, 9, 12, 16, 17, 24, 32, 48, 64, 128, 256, 512, 1024,
    ] {
        let size = mib * MIB;
        let written: Vec<u64> = (0..ROUNDS)
            .map(|_| {
                let block = block(size);
                time(|| drop(block))
            })
            .collect();
        println!("{mib} MiB: whole, freed at once {written:?}");

        let (mut rounds, mut moves) = (Vec::new(), Vec::new());
        for _ in 0..ROUNDS {
            let (mut block, mut times) = (block(size), Vec::new());
            let mut moved = Vec::new();
            while block.capacity() > PIECE {
                let (place, left) = (block.as_ptr(), block.capacity() - PIECE);
                let spent = time(|| {
                    block.truncate(left);
                    block.shrink_to(left);
                });
                times.push(spent);
                if block.as_ptr() != place {
                    moved.push((spent, (left + PIECE) >> 10));
                }
            }
            times.push(time(|| drop(block)));
            rounds.push(times);
            moves = moved;
        }
        println!("  realloc: longest {:?}", longest(&rounds, size));
        println!("  realloc: moved, in the last round {moves:?}");

        #[cfg(target_os = "macos")]
        {
            let (mut rounds, mut last) = (Vec::new(), Vec::new());
            for _ in 0..ROUNDS {
                let mut block = firth_vm_macos_memory::Block::of(block(size));
                let mut times = Vec::new();
                let mut in_pieces = true;
                while in_pieces && block.left() > PIECE {
                    times.push(time(|| in_pieces = block.give_back(PIECE)));
                }
                last.push(time(|| drop(block)));
                rounds.push(times);
            }
            println!(
                "  pages: longest {:?}, the block at last {last:?}",
                longest(&rounds, size)
            );
        }
    }
}
