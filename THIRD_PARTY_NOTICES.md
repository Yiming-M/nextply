# Third-party notices

Nextply is licensed under GPL-3.0 (see `LICENSE`). It builds in the components
below, each under its own licence. Their notices must ship with every source and
binary distribution of Nextply.

Pinned versions (see `Packages/NextplyKit/Package.resolved`):

- ArasanEmbedded 1.8.0 (revision 7d19d3384575fd6c5d28fa633caa4543bba05a41), which vendors
  Arasan at upstream commit 0b3ed483ce5ec56bb2690837a802089f99cf92af, the NNUE network
  `arasanv11-20261205.nnue` (35,217,152 bytes, SHA-256
  8c0299586f84a3366cbc7e1dd302fcc4faa9f3b238cee3aa5651f6e25400c635), and Fathom at
  c9c6fef0dddc05d2e242c183acf5833149ab676d.
- SwiftChessTools 1.5.0 (revision 782a52d28e833cfb3471352cafc5c9d3841fd6ec): ChessCore
  and ChessUCI.

Artwork in the app's asset catalogue:

- The mpchess chess pieces, from Lichess (lila) at commit
  5b44d719ec5913dd62aa965f4b8d21e60a00c2c1, in `Nextply/Assets.xcassets/Pieces`.

## ArasanEmbedded

https://github.com/Trickfest/ArasanEmbedded

```text
MIT License

Copyright (c) 2026 Mark Harris

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## Arasan chess engine and its NNUE network

https://github.com/jdart1/arasan-chess

```text
-----------------------------------------------------------------------------

                        Arasan Chess LICENSE

-----------------------------------------------------------------------------

Arasan chess engine software, including the contents of the src, book,
doc, prj, tests, and network directories of the software archive, is
distributed under the following License:
 
Copyright 1994-2026 by Jon Dart

 Permission is hereby granted, free of charge, to any person obtaining
 a copy of this software and associated documentation files (the
 "Software"), to deal in the Software without restriction, including
 without limitation the rights to use, copy, modify, merge, publish,
 distribute, sublicense, and/or sell copies of the Software, and to
 permit persons to whom the Software is furnished to do so, subject to
 the following conditions:

 The above copyright notice and this permission notice shall be
 included in all copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
 EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
 MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
 NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS
 BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN
 ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
 CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
```

## Fathom (Syzygy tablebase probing, compiled into Arasan)

https://github.com/jdart1/Fathom

```text
The MIT License (MIT)

Copyright (c) 2013-2018 Ronald de Man
Copyright (c) 2015 basil00
Copyright (c) 2016-2025 by Jon Dart

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## SwiftChessTools

https://github.com/Trickfest/SwiftChessTools

```text
MIT License

Copyright (c) 2026 Mark Harris

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### SwiftChessTools' own third-party notices

The following is SwiftChessTools' `NOTICE.md`, reproduced verbatim apart from heading levels.
Nextply no longer builds in ChessUI, so the ChessboardKit and piece-asset entries below
do not apply to it; the notice is kept whole as published.

### ChessKit

ChessCore includes code derived from ChessKit.

Original project: https://github.com/aperechnev/ChessKit

MIT License

Copyright (c) 2020 Alexander Perechnev

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

### ChessboardKit

ChessUI includes code derived from ChessboardKit.

Original project: https://github.com/rohanrhu/ChessboardKit

MIT License

Copyright (c) 2025 Oğuzhan Eroğlu <rohanrhu2@gmail.com>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

### Chess Piece Assets

ChessUI bundles normalized PNG derivatives of the following piece assets:

- Sashite Merida chess assets
  - Source: https://sashite.dev/assets/chess/
  - License: CC0 1.0 Universal
  - Notes: bundled from the white and black PNG piece downloads, based on Chess
    Merida Unicode.
- Art Deco Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Art Deco sprite sheet.
- Brutalist Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Brutalist sprite sheet.
- Origami Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Origami sprite sheet.
- Circuit Board Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Circuit Board sprite sheet.
- Blueprint Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Blueprint sprite sheet.
- Sports Monochrome chess pieces
  - Source: original generated artwork created for SwiftChessTools.
  - Notes: bundled as normalized transparent PNG derivatives of a generated
    monochrome Sports sprite sheet.

## mpchess chess pieces

https://github.com/lichess-org/lila/tree/5b44d719ec5913dd62aa965f4b8d21e60a00c2c1/public/piece/mpchess

The twelve piece drawings (`wK.svg` to `bP.svg`) are by Maxime Chupin
(https://github.com/chupinmaxime), who added them to Lichess in pull requests
lichess-org/lila#12698 and #12705. Lichess's `COPYING.md` lists `public/piece/mpchess`
under GPLv3 or later (that entry was added by the author in #12705). Nextply uses them
under GPL-3.0; the full text is in `LICENSE`.

Modified for Nextply: the black fills and outlines (`#000` and the near-black `#000002`
to `#000004`) are changed to `#1f2329`. The shapes are unchanged.
