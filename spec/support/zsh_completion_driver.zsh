# Runs gitflash's zsh completion function outside a completion widget, for
# spec/lib/gitflash/completion_spec.rb. Arguments: the script, then the words after
# `gitflash`, the last one being completed. compadd, _describe, _files and compset are
# stand-ins that print each candidate as it would stand on the command line: IPREFIX (the
# part compset moved out of the word) followed by the candidate.
setopt extendedglob
compdef() { :; }
_gitflash_offer() { local c; for c; [[ $c == ${PREFIX}* ]] && print -r -- "$IPREFIX$c"; }
compadd() {
  while [[ $1 == -* && $1 != -- ]]; do shift; done
  [[ $1 == -- ]] && shift; _gitflash_offer "$@"
}
_describe() { local -a items=("${(@P)4}"); _gitflash_offer "${items[@]%%:*}"; }
_files() { print -r -- "<files $*>"; }
compset() {
  [[ $1 == -P && $PREFIX == (#b)(${~2})* ]] || return 1
  IPREFIX+=$match[1]; PREFIX=${PREFIX#$match[1]}
}
source "$1"; shift
words=(gitflash "$@"); CURRENT=$#words; PREFIX=${words[-1]}; IPREFIX=''
# a return of 1 means no match; an error in _gitflash prints to stderr, which the spec checks
_gitflash || true
