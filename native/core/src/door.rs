//! The only way in: a few C functions that carry bytes, the same for every call there is or will be, on every system.
//! A face asks for room, writes its request straight into it and hands it over; it reads the answer where it lies and
//! gives that back. Room is wiped as it is let go, since it may have held a key or somebody's words.
use crate::calls::{answer, contract};
use std::alloc::{Layout, alloc, dealloc, handle_alloc_error};

/// No request or answer is longer: room is asked for before anything is known of what goes in it.
const MOST: usize = 1 << 30;

/// How long a room is lies before it, in a block of its own that keeps what follows on its boundary.
const BEFORE: usize = 16;

fn layout(len: usize) -> Layout {
    Layout::from_size_align(BEFORE + len, BEFORE).expect("a length below the most there is")
}

/// Wipes it in a way no compiler leaves out for being the last thing done to it.
fn wipe(bytes: &mut [u8]) {
    bytes.fill(0);
    zeroize::optimization_barrier(bytes);
}

/// What this build of the core offers, as a number a face checks against its own before anything else.
#[unsafe(no_mangle)]
pub extern "C" fn uplink_contract() -> u32 {
    contract()
}

/// Room for `len` bytes with all that is in `old`, which it takes the place of; null for a first one. Null where that is
/// too many. Hand it to a call, or give it back.
///
/// # Safety
/// As [`uplink_free`] for `old`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_room(old: *mut u8, len: usize) -> *mut u8 {
    if len > MOST {
        return std::ptr::null_mut();
    }
    let layout = layout(len);
    // SAFETY: the layout is never empty and begins with room for its length, and of the old room no more is copied than
    // both have.
    unsafe {
        let at = alloc(layout);
        if at.is_null() {
            handle_alloc_error(layout);
        }
        at.cast::<usize>().write(len);
        let room = at.add(BEFORE);
        if !old.is_null() {
            room.copy_from_nonoverlapping(old, len.min(uplink_len(old)));
            uplink_free(old);
        }
        room
    }
}

/// How long a room is.
///
/// # Safety
/// `room` must have come from here and not be given back.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_len(room: *const u8) -> usize {
    // SAFETY: the caller's word that this is a room, which has its length before it.
    unsafe { room.sub(BEFORE).cast::<usize>().read() }
}

/// Wipes a room and lets it go.
///
/// # Safety
/// `room` must be null, or have come from here and not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_free(room: *mut u8) {
    if !room.is_null() {
        // SAFETY: the caller's word that this is a room, and theirs to give back.
        unsafe {
            let len = uplink_len(room);
            wipe(std::slice::from_raw_parts_mut(room, len));
            dealloc(room.sub(BEFORE), layout(len));
        }
    }
}

/// Random bytes from the system, the only thing the core's plain calls ask of it.
pub fn random(bytes: &mut [u8]) {
    #[cfg(not(target_family = "wasm"))]
    getrandom::fill(bytes).expect("the system's random bytes");
    #[cfg(target_family = "wasm")]
    {
        #[link(wasm_import_module = "env")]
        unsafe extern "C" {
            fn uplink_random(at: *mut u8, len: usize);
        }
        // SAFETY: the browser's side writes that many bytes there and keeps neither (door_web.dart, uplink_core.js).
        unsafe { uplink_random(bytes.as_mut_ptr(), bytes.len()) }
    }
}

/// Runs the request in the first `len` bytes of `room` and lets the room go.
///
/// # Safety
/// `room` must have come from here, with as much of it written, and not be used again.
unsafe fn run(number: u32, room: *mut u8, len: usize) -> Vec<u8> {
    // SAFETY: the caller's word on it, and never more than the room has.
    unsafe {
        let said = answer(number, std::slice::from_raw_parts(room, len.min(uplink_len(room))));
        uplink_free(room);
        said
    }
}

/// Answers a request of `len` bytes on this thread. The answer is the caller's to read and give back; null where it is
/// too long.
///
/// # Safety
/// `room` must have come from here, with as much of it written, and is taken over.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_call(number: u32, room: *mut u8, len: usize) -> *mut u8 {
    // SAFETY: the caller's word on it, and fresh room of the answer's own length.
    unsafe {
        let mut said = run(number, room, len);
        let given = uplink_room(std::ptr::null_mut(), said.len());
        if !given.is_null() {
            given.copy_from_nonoverlapping(said.as_ptr(), said.len());
        }
        wipe(&mut said);
        given
    }
}

/// Requests answered on the core's own threads. A browser gives them to a worker with a copy of the core instead.
#[cfg(not(target_family = "wasm"))]
mod aside {
    use super::*;
    use std::collections::VecDeque;
    use std::ffi::c_void;
    use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
    use std::time::Duration;

    type Job = Box<dyn FnOnce() + Send>;

    /// What waits to be done, and the threads that do it.
    struct Hands {
        jobs: VecDeque<Job>,
        idle: usize,
        all: usize,
    }
    static HANDS: Mutex<Hands> = Mutex::new(Hands { jobs: VecDeque::new(), idle: 0, all: 0 });
    static MORE: Condvar = Condvar::new();
    /// How long a thread waits for something to do before it goes.
    const IDLE: Duration = Duration::from_secs(10);

    fn hands() -> MutexGuard<'static, Hands> {
        HANDS.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Has `job` done by a thread that is idle, or else a new one, so that a letter typed never waits for a film to be
    /// sealed. There are as many as the device has cores, four at least; past that it waits.
    fn put_aside(job: Job) {
        let mut hands = hands();
        hands.jobs.push_back(job);
        if hands.idle >= hands.jobs.len() {
            MORE.notify_one();
        } else if hands.all < std::thread::available_parallelism().map_or(4, |cores| cores.get().max(4)) {
            hands.all += 1;
            std::thread::Builder::new().name("uplink-core".into()).spawn(work).expect("a thread for the core");
        }
    }

    fn work() {
        let mut hands = hands();
        loop {
            if let Some(job) = hands.jobs.pop_front() {
                drop(hands);
                job();
                hands = self::hands();
                continue;
            }
            hands.idle += 1;
            let waited;
            (hands, waited) = MORE.wait_timeout(hands, IDLE).unwrap_or_else(PoisonError::into_inner);
            hands.idle -= 1;
            if waited.timed_out() && hands.jobs.is_empty() {
                hands.all -= 1;
                return;
            }
        }
    }

    /// `Dart_CObject` holding the one kind of message sent here, bytes the VM takes over (dart_native_api.h).
    #[repr(C)]
    pub(super) struct Message {
        kind: i32,
        pub(super) bytes: Bytes,
    }
    /// Its `as_external_typed_data`, on the boundary the union has for the 64-bit numbers also in it.
    #[repr(C, align(8))]
    pub(super) struct Bytes {
        kind: i32,
        pub(super) length: isize,
        pub(super) data: *mut u8,
        peer: *mut c_void,
        let_go: extern "C" fn(*mut c_void, *mut c_void),
    }
    const EXTERNAL_TYPED_DATA: i32 = 8;
    const UINT8: i32 = 2;

    extern "C" fn let_go(_: *mut c_void, peer: *mut c_void) {
        // SAFETY: `peer` is the box of one answer made below, and whoever has the message calls this once.
        wipe(&mut unsafe { Box::from_raw(peer.cast::<Vec<u8>>()) });
    }

    /// Answers a request on one of the core's threads, posting it to `port` with `ticket` in the four bytes after the
    /// outcome. `post` is the Dart VM's own `Dart_PostCObject`.
    ///
    /// # Safety
    /// As [`uplink_call`] for `room`, and `post` must be that function of the running VM.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_ask(
        port: i64,
        post: extern "C" fn(i64, *mut c_void) -> bool,
        ticket: u32,
        number: u32,
        room: *mut u8,
        len: usize,
    ) {
        struct Room(*mut u8);
        // SAFETY: a room is one owner's at a time, and was handed over with the request.
        unsafe impl Send for Room {}
        let room = Room(room);
        let job = move || {
            // The whole of it moves here, not the pointer alone.
            let room = room;
            // SAFETY: the caller's word on it, and nothing else holds it now.
            let mut said = Box::new(unsafe { run(number, room.0, len) });
            said[4..8].copy_from_slice(&ticket.to_le_bytes());
            let (length, data) = (said.len() as isize, said.as_mut_ptr());
            let peer = Box::into_raw(said).cast();
            let mut message = Message { kind: EXTERNAL_TYPED_DATA, bytes: Bytes { kind: UINT8, length, data, peer, let_go } };
            // Not taken: the isolate that asked is gone, and the answer is nobody's.
            if !post(port, (&raw mut message).cast()) {
                let_go(std::ptr::null_mut(), peer);
            }
        };
        put_aside(Box::new(job));
    }
}

/// Kotlin's way in, for what Android runs with no Dart about: a call by its name, the request and the answer as bytes.
#[cfg(any(target_os = "android", feature = "jni"))]
mod android {
    use jni::JNIEnv;
    use jni::objects::{JByteArray, JObject, JString};
    use jni::sys::jbyteArray;

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_infamousvague_ghostmessaging_Core_call(
        mut env: JNIEnv,
        _: JObject,
        name: JString,
        request: JByteArray,
    ) -> jbyteArray {
        let mut run = || {
            let name: String = env.get_string(&name).ok()?.into();
            let number = crate::calls::all().position(|call| call.name == name)?;
            let mut request = env.convert_byte_array(&request).ok()?;
            let mut said = crate::calls::answer(number as u32, &request);
            super::wipe(&mut request);
            let given = env.byte_array_from_slice(&said).ok()?.into_raw();
            super::wipe(&mut said);
            Some(given)
        };
        run().unwrap_or(std::ptr::null_mut())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::calls::Outcome;
    use std::sync::mpsc::{Receiver, Sender, channel};
    use std::sync::{LazyLock, Mutex};

    #[test]
    fn a_request_goes_in_and_an_answer_comes_out() {
        // SAFETY: room with none of it written, handed over; the answer is read before it is given back.
        unsafe {
            let given = uplink_call(u32::MAX, uplink_room(std::ptr::null_mut(), 9), 0);
            assert_eq!(std::slice::from_raw_parts(given, uplink_len(given)), [Outcome::Unread as u32, 0].map(u32::to_le_bytes).concat());
            assert_eq!(given.align_offset(16), 0);
            uplink_free(given);
            uplink_free(std::ptr::null_mut());
            assert!(uplink_room(std::ptr::null_mut(), MOST + 1).is_null());
        }
    }

    #[test]
    fn a_larger_room_has_what_the_smaller_had() {
        // SAFETY: each room is written as far as it goes, and only the last is given back.
        unsafe {
            let small = uplink_room(std::ptr::null_mut(), 3);
            small.copy_from_nonoverlapping([1, 2, 3].as_ptr(), 3);
            let large = uplink_room(small, 40);
            assert_eq!((uplink_len(large), std::slice::from_raw_parts(large, 3)), (40, &[1, 2, 3][..]));
            uplink_free(large);
        }
    }

    #[test]
    fn an_answer_put_aside_comes_with_its_ticket() {
        type Ends = (Mutex<Sender<Vec<u8>>>, Mutex<Receiver<Vec<u8>>>);
        static SAID: LazyLock<Ends> = LazyLock::new(|| {
            let (give, take) = channel();
            (Mutex::new(give), Mutex::new(take))
        });
        // Reads the message as the VM would, and refuses it, so that the core lets it go.
        extern "C" fn post(_: i64, message: *mut std::ffi::c_void) -> bool {
            // SAFETY: the message made in `uplink_ask`, there until this returns.
            let bytes = unsafe {
                let bytes = &(*message.cast::<aside::Message>()).bytes;
                std::slice::from_raw_parts(bytes.data, bytes.length as usize).to_vec()
            };
            SAID.0.lock().unwrap().send(bytes).unwrap();
            false
        }
        for ticket in 0..20 {
            // SAFETY: as above.
            unsafe { aside::uplink_ask(1, post, ticket, u32::MAX, uplink_room(std::ptr::null_mut(), 0), 0) };
        }
        let mut tickets: Vec<_> = (0..20).map(|_| SAID.1.lock().unwrap().recv().unwrap()[4]).collect();
        tickets.sort_unstable();
        assert_eq!(tickets, (0..20).collect::<Vec<u8>>());
    }
}
