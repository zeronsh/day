(() => {
  const { defineProperty, defineProperties } = Object, { captureStackTrace } = Error, { fromCharCode } = String;
  const { fromBase64 } = Uint8Array, { apply } = Reflect, { toBase64 } = Uint8Array.prototype, { charCodeAt } = String.prototype;
  const codes = { __proto__: null };
  class DOMException {
    #name;
    #message;
    constructor(message = "", name = "Error") {
      this.#message = `${message}`;
      this.#name = `${name}`;
      captureStackTrace(this, DOMException);
    }
    get name() { return this.#name; }
    get message() { return this.#message; }
    get code() { return codes[this.#name] ?? 0; }
  }
  const { prototype } = DOMException;
  Object.setPrototypeOf(prototype, Error.prototype);
  for (const key of ["name", "message", "code"]) defineProperty(prototype, key, { enumerable: true });
  defineProperty(prototype, Symbol.toStringTag, { value: "DOMException", configurable: true });
  "IndexSize DOMStringSize HierarchyRequest WrongDocument InvalidCharacter NoDataAllowed NoModificationAllowed NotFound NotSupported InUseAttribute InvalidState Syntax InvalidModification Namespace InvalidAccess Validation TypeMismatch Security Network Abort URLMismatch QuotaExceeded Timeout InvalidNodeType DataClone".split(" ").forEach((word, i) => {
    const value = i + 1, constant = { value, enumerable: true };
    const name = word === "DOMStringSize" ? "DOMSTRING_SIZE" : word === "URLMismatch" ? "URL_MISMATCH" : word.replace("InUse", "Inuse").replace(/(?<=[a-z])[A-Z]/g, "_$&").toUpperCase();
    defineProperty(DOMException, `${name}_ERR`, constant);
    defineProperty(prototype, `${name}_ERR`, constant);
    if (i !== 1 && i !== 5 && i !== 15) codes[`${word}Error`] = value;
  });
  const invalid = text => new DOMException(text, "InvalidCharacterError");
  const own = {
    btoa(string) {
      if (arguments.length === 0) throw new TypeError("btoa requires at least 1 argument");
      const text = `${string}`, bytes = new Uint8Array(text.length);
      for (let i = 0; i < bytes.length; i++) {
        const c = apply(charCodeAt, text, [i]);
        if (c > 255) throw invalid("String contains an invalid character");
        bytes[i] = c;
      }
      return apply(toBase64, bytes, []);
    },
    atob(string) {
      if (arguments.length === 0) throw new TypeError("atob requires at least 1 argument");
      let bytes, text = "";
      try { bytes = apply(fromBase64, Uint8Array, [`${string}`]); } catch { throw invalid("The string to be decoded is not correctly encoded"); }
      for (let i = 0; i < bytes.length; i++) text += fromCharCode(bytes[i]);
      return text;
    },
  };
  for (const name of ["atob", "btoa"]) defineProperty(globalThis, name, { value: own[name], writable: true, configurable: true, enumerable: true });
  defineProperty(globalThis, "DOMException", { value: DOMException, writable: true, configurable: true });
  delete globalThis.console;
  delete globalThis.print;
})();
