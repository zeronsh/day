const LISTS = {
  v8: {
    "message text": `error-tostring-omit.js es6/reflect-prevent-extensions.js es6/string-endswith.js es6/reflect-define-property.js es6/iteration-semantics.js
      function-call.js harmony/async-for-of-non-iterable.js harmony/bigint/tostring-toolong.js json-errors.js object-define-property.js regress/regress-1980.js
      regress/regress-crbug-770581.js regress/regress-4266.js regress/regress-6142.js regress/regress-3159.js async-stack-traces-promise-any.js`,
    "the limits differ": `regress/regress-1255368.js regress/regress-896326.js regress/regress-crbug-740398.js regress/regress-1215653.js regress/regress-504697280.js
      regress/regress-509312809.js regress/regress-542636068.js regress/regress-803750.js regress/regress-crbug-614727.js regress/regress-1166138.js
      regress/regress-358090.js regress/regress-588043808.js big-array-literal.js big-object-literal.js compiler/regress-crbug-1226264.js regress/regress-10931.js
      regress/regress-11491.js regress/regress-380416869.js regress/regress-786573.js json-stringify-recursive.js maglev/regress-525732296.js
      regress/regress-crbug-178790.js regress/regress-crbug-781583.js turboshaft/regress-380487911.js turboshaft/regress-588927260.js es6/proxies-ownkeys.js
      maglev/regress-498816446-3.js regress/regress-1006670.js regress/regress-344664770.js regress/regress-573263262.js regress/regress-655573.js
      regress/regress-crbug-1104608.js regress/regress-crbug-724153.js regress/regress-crbug-813450.js regress/regress-crbug-913222.js array-isarray.js
      es6/typedarray-construct-offset-not-smi.js es6/typedarray-set-bytelength-not-smi.js maglev/regress-521604719.js turbolev/regress-359266991.js
      regress/regress-1320641.js regress/regress-578481635.js regress/regress-v8-12472.js compiler/conditional-chain.js harmony/function-tostring.js regress/regress-crbug-902672.js`,
    "fills memory or loops without end until a limit": `array-concat.js lower_limits_mode/string-normalize-icu4x-invalid-length.js lower_limits_mode/regress/regress-crbug-437245082.js regress/regress-578775.js es6/proxies-prototype-target-stackoverflow.js regress/regress-740784.js
      es6/instanceof-proxies.js regress/regress-599414-array-concat-fast-path.js lower_limits_mode/regress/regress-crbug-405910175-map.js
      lower_limits_mode/regress/regress-crbug-405910175-set.js lower_limits_mode/regress/regress-582654050.js regress/regress-331074427.js`,
    "V8 differs from the specification": `es6/typedarray-map.js regress/regress-1176504.js regress/regress-crbug-1105383.js regress/regress-crbug-1459172.js
      compiler/dataview-detached.js compiler/typedarray-resizablearraybuffer.js regress/regress-crbug-1344549.js es6/block-sloppy-function.js
      es6/proxies-with-unscopables.js keyed-load-null-receiver.js harmony/regexp-property-binary.js regress/regress-crbug-387031.js
      fuzz-accessors.js regress/regress-5566.js`,
    "left to the implementation": `number-tostring-big-integer.js regress/regress-1170.js maglev/initialize-fixed-double-array-nan.js random-bit-correlations.js regress/regress-5216.js
      regress/regress-693500.js es6/generator-input-not-retained.js weakrefs/minor-gc-cleanup-is-not-a-microtask.js weakrefs/cleanup-is-not-a-microtask.js
      weakrefs/minor-gc-reclaims-unreachable-weak-cell-target.js`,
    "the global object of d8": `global-prototypes.js keyed-call-ic.js es6/object-tostring.js this.js regress/regress-124.js regress/regress-1199637.js`,
    "not in this host": `turbolev/has-in-prototype-chain-wasm.js regress-332570754.js regress/regress-381390367.js regress/wasm/regress-crbug-1502180.js
      regress/wasm/regress-10126-streaming.js regress/regress-579023000.mjs`,
  },
  webkit: {
    "message text": `eval-indirect.js number-to-string-with-radix-invalid.js ftl-osr-entry-order-reverse.js llint-stack-overflow-location.js native-error-properties.js
      bug-165091.js regexp-bol-optimize-out-of-stack.js regexp-dot-star-enclosure-contains-capturing-terms-out-of-stack.js
      regexp-quantify-atom-copy-term-out-of-stack.js`,
    "the limits differ": `json-parse-very-nested-complex.js json-parse-very-nested.js string-conversion-recursion.js tail-call-stacks.js typed-array-set-large-offset.js
      typed-array-set-large.js destructuring-pattern-deep-recursion.js many-nested-functions-parser-stack-overflow.js regress-173035.js
      incorrect-exception-assertion-in-operationRegExpExecNonGlobalOrSticky.js`,
    "private fields on objects that are not extensible, a proposal": `class-fields-private-seal.js class-fields-private-freeze.js class-fields-private-prevent-extensions.js
      private-method-on-sealed-objects.js`,
    "a detached or out of bounds DataView has length 0 in test262": `detached-buffer-typeerror.js handler-ic-intrinsic-getters.js dataview-byte-length-small-array-oob.js
      dataview-byte-length-small-array-oob-baseline.js dataview-byte-length-dce-resizable.js v8-dataview-resizablearraybuffer.js`,
    "JavaScriptCore differs from the specification": `arrow-functions-as-default-parameter-values.js regexp-unicode-nonbmp-advance-latch-bug.js`,
    "left to the implementation": `for-in-own-structure-mode-at-site-with-multiple-modes.js proxy-for-in.js array-sort-inline-bigint-comparator.js
      function-bind-throw.js function-bind-double-wrap-throw.js function-bind-double-wrap-throw-more.js`,
    "runs for as long as the shell lets it": `osr-exit-attempts-to-find-stubinfo-which-is-cleared-by-previous-baseline-to-llint-conversion.js`,
    "not in this host": `structured-clone-shared-strings.js`,
  },
  gecko: {
    "message text": `ion/bug1060398.js latin1/decompiler.js basic/bug934997.js basic/function-tosource-func-proto.js`,
    "the limits differ": `large-arraybuffers/basic.js large-arraybuffers/bug1966614.js large-arraybuffers/bug1998050-1.js large-arraybuffers/bug1998050-2.js
      large-arraybuffers/megamorphic-setprop-typed-array.js large-arraybuffers/address-offset-overflow.js large-arraybuffers/arraybuffer-transfer.js
      large-arraybuffers/jit-alloc-big.js large-arraybuffers/atomics.js parser/bug-1263355-38.js errors/decompiler-stack-overflow.js ion/bug866611.js
      errors/bug1745907.js ion/recover-arrays.js regexp/bug1922659.js baseline/bug1238815.js strings/bug1972669.js`,
    "function.arguments": `function/bug-1751660.js basic/testBug668479.js`,
    "left to the implementation": `basic/fdlibm-for-sin-cos-tan-argument.js auto-regress/bug1357330.js`,
    "test262 expects no argument": `explicit-resource-management/alias-to-async-iterator-returns-passes-arguments.js`,
    "a setter that installs a return method during a swap": `cacheir/optimize-get-iterator-5.js`,
    "a detached or out of bounds DataView has length 0 in test262": `dataview/throws-on-detached.js`,
    "not in this host": `basic/bug972961.js auto-regress/bug1343513-2.js gc/bug-1689794.js modules/bytes-module-rooting-hazard.js modules/cyclic-import.js`,
  },
};

export function known(suite) {
  return Object.fromEntries(Object.entries(LISTS[suite] ?? {}).flatMap(([why, paths]) => paths.split(/\s+/).map((path) => [path, why])));
}
