use crate::error::Result;
use crate::raw;
use crate::scope::Scope;

const KEEP: &str = "(function (names) {
	const { getOwnPropertyNames, getOwnPropertyDescriptor } = {}.constructor
	for (const name of getOwnPropertyNames(this)) {
		if (!names.includes(name) && getOwnPropertyDescriptor(this, name).configurable) delete this[name]
	}
})";

impl<'s> Scope<'s> {
    pub fn remove_globals(&self, names: &[&str]) -> Result<()> {
        names.iter().try_for_each(|name| self.global().remove(self, *name))
    }

    pub fn keep_globals(&self, names: &[&str]) -> Result<()> {
        self.eval("sandbox", KEEP)?.call(self, (names.to_vec(),)).map(drop)
    }

    pub fn freeze_globals(&self) -> Result<()> {
        self.done(unsafe { raw::day_freeze(self.raw()) })
    }

    pub fn set_eval(&self, allowed: bool) {
        unsafe { raw::day_set_eval(self.raw(), allowed) }
    }
}
