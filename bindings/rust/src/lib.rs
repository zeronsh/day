#![deny(unsafe_op_in_unsafe_fn)]

mod class;
mod convert;
mod error;
mod function;
#[cfg(miri)]
mod mock;
mod module;
pub mod raw;
mod reference;
mod sandbox;
mod scope;
#[cfg(feature = "serde")]
mod serde;
mod task;
mod value;
mod vm;

pub use class::{Class, Host};
pub use convert::{Bytes, FromJs, IntoJs, Owned};
pub use error::{Error, ErrorKind, Result};
pub use function::{Args, FromArgs, IntoArgs};
pub use module::Loader;
pub use reference::{Ref, Resolver};
pub use scope::{Nested, Scope};
#[cfg(feature = "serde")]
pub use serde::Serde;

pub use task::{Drive, Settle};
pub use value::{Key, PromiseState, Type, Value};
pub use vm::{Interrupter, Level, Vm};
