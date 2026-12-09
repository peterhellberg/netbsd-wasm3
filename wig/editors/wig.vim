" Wig language support for Vim/Neovim.
"
" Source this file from your vimrc, or drop it in a plugin directory:
"
"   source /path/to/netbsd-wasm3/wig/editors/wig.vim
"
" Provides *.wig filetype detection and completion for the wex.* builtins.
" Use <C-x><C-o> or <C-x><C-u> in insert mode.
"
" Keep s:wex in sync with the output of `wig builtins`.

let s:wex = [
      \ 'wex.WIDTH',
      \ 'wex.HEIGHT',
      \ 'wex.LEFT',
      \ 'wex.RIGHT',
      \ 'wex.UP',
      \ 'wex.DOWN',
      \ 'wex.Z',
      \ 'wex.X',
      \ 'wex.cls(',
      \ 'wex.pset(',
      \ 'wex.rect(',
      \ 'wex.circ(',
      \ 'wex.line(',
      \ 'wex.tri(',
      \ 'wex.blit(',
      \ 'wex.pal(',
      \ 'wex.text(',
      \ 'wex.btn(',
      \ 'wex.btnp(',
      \ 'wex.mx(',
      \ 'wex.my(',
      \ 'wex.mbtn(',
      \ ]

function! WigComplete(findstart, base) abort
  if a:findstart
    let line = getline('.')
    let col = col('.') - 1
    let start = col
    while start > 0 && line[start - 1] =~# '[A-Za-z0-9_.]'
      let start -= 1
    endwhile
    return start
  endif

  let matches = []
  for item in s:wex
    if stridx(item, a:base) == 0
      call add(matches, item)
    endif
  endfor
  return matches
endfunction

augroup wig
  autocmd!
  autocmd BufRead,BufNewFile *.wig setfiletype wig
  autocmd FileType wig setlocal omnifunc=WigComplete completefunc=WigComplete
augroup END
