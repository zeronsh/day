use crate::convert::IntoJs;
use crate::raw;
use crate::reference::Ref;
use crate::scope::Scope;
use crate::value::{with_cstr, Type, Value};
use std::any::Any;
use std::borrow::Cow;
use std::fmt;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Mutex, PoisonError};

pub(crate) fn contain(work: impl FnOnce()) {
    if let Err(payload) = catch_unwind(AssertUnwindSafe(work)) {
        let _ = catch_unwind(AssertUnwindSafe(|| drop(payload))).map_err(std::mem::forget);
    }
}

pub type Result<T, E = Error> = std::result::Result<T, E>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorKind {
    Exception,
    Conversion,
    Host,
    TimeLimit,
    Interrupted,
    Panic,
    Stalled,
    Foreign,
    Create,
}

pub struct Error(Box<Repr>);

fn common(name: &str) -> Cow<'static, str> {
    match ["Error", "TypeError", "RangeError", "SyntaxError", "ReferenceError"].into_iter().find(|common| *common == name) {
        Some(common) => common.into(),
        None => name.to_string().into(),
    }
}

fn trace_start(text: &str) -> Option<usize> {
    text.as_bytes().windows(8).position(|bytes| bytes == b"\n    at ").map(|at| at + 1)
}

struct Repr {
    kind: ErrorKind,
    name: Cow<'static, str>,
    message: String,
    stack: String,
    thrown: Option<Ref>,
    payload: Mutex<Option<Box<dyn Any + Send>>>,
    source: Option<Box<dyn std::error::Error + Send + Sync>>,
}

impl Error {
    pub(crate) fn new(kind: ErrorKind, name: impl Into<Cow<'static, str>>, message: impl Into<String>) -> Error {
        Error(Box::new(Repr {
            kind,
            name: name.into(),
            message: message.into(),
            stack: String::new(),
            thrown: None,
            payload: Mutex::new(None),
            source: None,
        }))
    }

    pub fn msg(message: impl fmt::Display) -> Error {
        Error::new(ErrorKind::Host, "Error", message.to_string())
    }

    pub fn type_error(message: impl fmt::Display) -> Error {
        Error::new(ErrorKind::Host, "TypeError", message.to_string())
    }

    pub fn range_error(message: impl fmt::Display) -> Error {
        Error::new(ErrorKind::Host, "RangeError", message.to_string())
    }

    pub fn host(source: impl Into<Box<dyn std::error::Error + Send + Sync>>) -> Error {
        let source = source.into();
        let mut error = Error::msg(&source);
        error.0.source = Some(source);
        error
    }

    pub fn thrown<'s>(scope: &Scope<'s>, value: impl IntoJs<'s>) -> Error {
        match value.into_js(scope) {
            Ok(value) => Error::caught(scope, value),
            Err(error) => error,
        }
    }

    pub(crate) fn conversion(scope: &Scope<'_>, expected: &str, value: Value<'_>) -> Error {
        let found = Type::of(scope, value).name();
        Error::new(ErrorKind::Conversion, "TypeError", format!("expected {expected}, got {found}"))
    }

    pub(crate) fn context(mut self, context: impl fmt::Display) -> Error {
        if self.0.kind == ErrorKind::Conversion {
            self.0.message = format!("{context}: {}", self.0.message);
        }
        self
    }

    pub(crate) fn caught<'s>(scope: &Scope<'s>, value: Value<'s>) -> Error {
        let frame = unsafe { scope.frame() };
        let error = Error::describe(scope, value);
        drop(frame);
        error
    }

    fn describe<'s>(scope: &Scope<'s>, value: Value<'s>) -> Error {
        let (vm, core) = (scope.raw(), scope.core());
        if unsafe { raw::day_is_interrupt(vm, value.raw()) } {
            let text = value.inspect(scope);
            let (first, stack) = text.split_once('\n').unwrap_or((&text, ""));
            let timed = first.contains("Time limit") || !first.contains("Interrupted") && core.timed.get();
            let (kind, message) = if timed { (ErrorKind::TimeLimit, "Time limit exceeded") } else { (ErrorKind::Interrupted, "Interrupted") };
            let mut error = Error::new(kind, "Error", message);
            error.0.stack = stack.into();
            return error;
        }
        if let Some((held, payload)) = core.panic.take() {
            if unsafe { raw::day_equal(vm, raw::day_held(vm, held), value.raw()) } {
                unsafe { raw::day_drop(vm, held) };
                return Error::panicked(payload);
            }
            core.panic.set(Some((held, payload)));
        }
        let mut error = Error::new(ErrorKind::Exception, "", "");
        if value.is_object(scope) {
            let part = |name: &std::ffi::CStr| unsafe {
                let part = raw::day_get(vm, value.raw(), name.as_ptr());
                if raw::day_typeof(vm, part) == raw::DAY_EXCEPTION {
                    raw::day_take_exception(vm);
                    return None;
                }
                Some(Value::new(part))
            };
            let name = part(c"name").map(|name| name.with_str(scope, common).unwrap_or_default());
            let [message, stack] = [c"message", c"stack"].map(|name| part(name).map(|part| part.string(scope).unwrap_or_default()));
            let whole = name.is_some() && message.is_some() && stack.is_some();
            let told = if whole { String::new() } else { value.inspect(scope) };
            if !whole {
                let first = &told[..trace_start(&told).map_or(told.len(), |at| at - 1)];
                let (told_name, told_message) = first.split_once(": ").filter(|(name, _)| name.chars().all(char::is_alphanumeric)).unwrap_or(("", first));
                error.0.name = told_name.to_string().into();
                error.0.message = told_message.into();
            }
            if let Some(name) = name {
                error.0.name = name;
            }
            if let Some(message) = message {
                error.0.message = message;
            }
            let mut stack = stack.unwrap_or(told);
            stack.drain(..trace_start(&stack).unwrap_or(stack.len()));
            error.0.stack = stack;
        }
        if error.0.name.is_empty() && error.0.message.is_empty() {
            error.0.message = value.string(scope).unwrap_or_else(|| value.inspect(scope));
        }
        error.0.thrown = Some(Ref::new(scope, value));
        error
    }

    pub(crate) fn panicked(payload: Box<dyn Any + Send>) -> Error {
        let text = payload.downcast_ref::<&str>().copied().or_else(|| payload.downcast_ref::<String>().map(String::as_str));
        let message = format!("a host function panicked: {}", text.unwrap_or("no message"));
        let error = Error::new(ErrorKind::Panic, "Error", message);
        *error.0.payload.lock().unwrap_or_else(PoisonError::into_inner) = Some(payload);
        error
    }

    pub(crate) fn throw(self, scope: &Scope<'_>) -> raw::day_value {
        let vm = scope.raw();
        if let Some(value) = self.0.thrown.as_ref().and_then(|thrown| thrown.get(scope).ok()) {
            return unsafe { raw::day_throw(vm, value.raw()) };
        }
        let kind = match &*self.0.name {
            "TypeError" => raw::DAY_TYPE_ERROR,
            "RangeError" => raw::DAY_RANGE_ERROR,
            "SyntaxError" => raw::DAY_SYNTAX_ERROR,
            "ReferenceError" => raw::DAY_REFERENCE_ERROR,
            _ => raw::DAY_ERROR,
        };
        let failed = with_cstr(&self.0.message, |message| unsafe { raw::day_throw_error(vm, kind, message) });
        if let Some(payload) = self.into_panic() {
            let core = scope.core();
            unsafe {
                let value = raw::day_take_exception(vm);
                if let Some((held, _)) = core.panic.replace(Some((raw::day_hold(vm, value), payload))) {
                    raw::day_drop(vm, held);
                }
                return raw::day_throw(vm, value);
            }
        }
        failed
    }

    pub fn kind(&self) -> ErrorKind {
        self.0.kind
    }

    pub fn name(&self) -> &str {
        &self.0.name
    }

    pub fn message(&self) -> &str {
        &self.0.message
    }

    pub fn stack(&self) -> &str {
        &self.0.stack
    }

    pub fn is_stop(&self) -> bool {
        matches!(self.0.kind, ErrorKind::TimeLimit | ErrorKind::Interrupted)
    }

    pub fn value(&self) -> Option<&Ref> {
        self.0.thrown.as_ref()
    }

    pub fn into_panic(self) -> Option<Box<dyn Any + Send>> {
        self.0.payload.into_inner().unwrap_or_else(PoisonError::into_inner)
    }
}

impl<'s> IntoJs<'s> for Error {
    fn into_js(self, scope: &Scope<'s>) -> Result<Value<'s>> {
        self.throw(scope);
        scope.checked(unsafe { raw::day_take_exception(scope.raw()) })
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match (&*self.0.name, self.0.message.as_str()) {
            ("", message) => f.write_str(message),
            (name, "") => f.write_str(name),
            (name, message) => write!(f, "{name}: {message}"),
        }
    }
}

impl fmt::Debug for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self} ({:?})", self.0.kind)?;
        if self.0.stack.is_empty() { Ok(()) } else { write!(f, "\n{}", self.0.stack) }
    }
}

impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        self.0.source.as_ref().map(|source| &**source as _)
    }
}

impl From<String> for Error {
    fn from(message: String) -> Error {
        Error::msg(message)
    }
}

impl From<&str> for Error {
    fn from(message: &str) -> Error {
        Error::msg(message)
    }
}

impl From<std::io::Error> for Error {
    fn from(error: std::io::Error) -> Error {
        Error::host(error)
    }
}
