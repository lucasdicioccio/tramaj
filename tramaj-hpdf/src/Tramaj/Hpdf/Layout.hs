{-# LANGUAGE RecordWildCards #-}

-- | The pure half of the PDF fold: a tramaj 'Node' becomes a list of pages,
-- each a list of text runs and rules at absolute positions. Nothing here
-- knows about HPDF; font metrics come in as a 'Metrics' record, so the layout
-- can be tested with any width function and drawn by any backend.
--
-- The fold has two steps:
--
-- 1. 'nodeBlocks' reads the tree as a document: a fixed set of tags
--    ('blockTags', 'inlineTags') get a meaning, and any other tag is a plain
--    block container, so an unknown element still shows its content rather
--    than vanishing. Only @img@ (@src@, @width@, @height@, @align@, @alt@)
--    and table cells (@align@) read attributes; actions are ignored: a PDF
--    page has no handler to wire an action to.
--
-- 2. 'layoutPages' breaks each paragraph into lines (greedy, at spaces) and
--    the lines into pages.
module Tramaj.Hpdf.Layout
  ( -- * Styles
    Face (..)
  , Style (..)
  , bodyStyle

    -- * Document blocks
  , Inline (..)
  , Block (..)
  , Align (..)
  , Cell (..)
  , nodeBlocks
  , blockTags
  , inlineTags
  , renderScalar

    -- * Placing blocks on pages
  , Metrics (..)
  , PageSpec (..)
  , a4
  , Placed (..)
  , layoutPages
  , columnWidths
  , replaceUnencodable
  , replacementChar
  , missingGlyphs
  ) where

import Control.Applicative ((<|>))
import Data.List (intercalate, transpose)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Maybe (fromMaybe, isJust)
import Data.Text (Text)
import qualified Data.Text as T
import Tramaj.Json (Json (..), formatFloat, formatInteger, stringify)
import Tramaj.Node (Node (..), NodeAttribute (..))

-- Styles ---------------------------------------------------------------------

-- | The six faces the fold uses: Noto Sans and Noto Sans Mono by default, or
-- the PDF standard 14 fonts (Helvetica and Courier families), in "Tramaj.Hpdf".
data Face = Regular | Bold | Italic | BoldItalic | Mono | MonoBold
  deriving stock (Eq, Ord, Show, Enum, Bounded)

-- | A face at a size in points. HPDF sizes fonts in whole points.
data Style = Style {styleFace :: Face, styleSize :: Int}
  deriving stock (Eq, Ord, Show)

bodyStyle :: Style
bodyStyle = Style Regular 11

-- Blocks ---------------------------------------------------------------------

-- | A styled run of inline text. A run may hold @\\n@, a forced line break
-- (from @br@, or a newline in @pre@).
data Inline = Inline Style Text
  deriving stock (Eq, Show)

data Block
  = -- | A paragraph: runs wrapped into lines.
    Para
      { paraIndent :: Double
      -- ^ left indent, in points from the left margin
      , paraBefore :: Double
      -- ^ vertical space above, dropped at the top of a page
      , paraAfter :: Double
      -- ^ vertical space below
      , paraMarker :: Maybe Inline
      -- ^ a list bullet or number, set in the gutter left of the indent
      , paraPre :: Bool
      -- ^ preformatted: spaces kept, lines break only at @\\n@ (and at the
      -- right margin, by character, when a line does not fit)
      , paraRuns :: [Inline]
      }
  | -- | A horizontal rule from the indent to the right margin.
    Rule Double
  | -- | An image, on a line of its own.
    Image
      { imgIndent :: Double
      , imgSrc :: Text
      -- ^ the @src@ attribute, looked up with 'imageSize'
      , imgWidth :: Maybe Double
      -- ^ the @width@ attribute, in points
      , imgHeight :: Maybe Double
      -- ^ the @height@ attribute, in points
      , imgAlign :: Align
      , imgAlt :: Text
      -- ^ shown in place of an image the backend could not load
      }
  | -- | A table: header rows (repeated at the top of each page the table
    -- runs onto) and body rows, laid out as a grid.
    Table
      { tblIndent :: Double
      , tblHead :: [[Cell]]
      , tblBody :: [[Cell]]
      }
  deriving stock (Eq, Show)

data Align = AlignLeft | AlignCenter | AlignRight
  deriving stock (Eq, Show)

-- | A table cell: its text, with @\n@ between the paragraphs it holds.
data Cell = Cell
  { cellAlign :: Maybe Align
  -- ^ the @align@ attribute, or right for a cell that holds a number;
  -- 'Nothing' is left, except that a header cell takes the alignment of
  -- the column's first body cell
  , cellRuns :: [Inline]
  }
  deriving stock (Eq, Show)

-- | Tags read as blocks with a meaning of their own. Any tag in neither
-- this list nor 'inlineTags' is a block container with no styling.
blockTags :: [Text]
blockTags = ["h1", "h2", "h3", "h4", "h5", "h6", "p", "ul", "ol", "li", "pre", "blockquote", "hr", "img", "table"]

-- | Tags read as inline: their content flows within the surrounding
-- paragraph. @br@ is a forced line break.
inlineTags :: [Text]
inlineTags =
  [ "span", "a", "strong", "b", "em", "i", "code", "kbd", "samp", "var"
  , "small", "sub", "sup", "u", "s", "mark", "abbr", "cite", "q", "time"
  , "label", "button", "br"
  ]

data Ctx = Ctx {ctxStyle :: Style, ctxIndent :: Double, ctxPre :: Bool}

rootCtx :: Ctx
rootCtx = Ctx bodyStyle 0 False

listIndent :: Double
listIndent = 18

-- | Reads a node as a document. A fragment contributes its children with no
-- wrapper; inline content that sits directly in a container is gathered
-- into paragraphs between its block siblings.
nodeBlocks :: Node -> [Block]
nodeBlocks n = containerBlocks rootCtx [n]

-- What one node contributes to its container: inline runs, or whole blocks.
data Piece = PInline Inline | PBlocks [Block]

pieces :: Ctx -> Node -> [Piece]
pieces ctx = \case
  NText v _ -> [PInline (Inline (ctxStyle ctx) (renderScalar v))]
  NFragment cs _ -> concatMap (pieces ctx) cs
  NElement tag attrs val cs _
    | tag == "br" -> [PInline (Inline (ctxStyle ctx) "\n")]
    | tag `elem` inlineTags -> concatMap (pieces (inlineCtx tag ctx)) (withValue val cs)
    | tag == "img" -> [PBlocks [imageBlock ctx attrs]]
    | tag == "table" -> [PBlocks (tableBlocks ctx (withValue val cs))]
    | otherwise -> [PBlocks (elementBlocks ctx tag (withValue val cs))]

-- | The first attribute of that name.
attr :: Text -> [NodeAttribute] -> Maybe Json
attr name as = case [v | NAttr k v <- as, k == name] of
  v : _ -> Just v
  [] -> Nothing

-- | A length attribute in points: a number, or a string such as @"72"@,
-- @"72pt"@ or @"72px"@ (a pixel is a point).
lengthAttr :: Text -> [NodeAttribute] -> Maybe Double
lengthAttr name as = case attr name as of
  Just (JInt i) -> Just (fromIntegral i)
  Just (JFloat d) -> Just d
  Just (JString s) -> case reads (T.unpack (stripUnit (T.strip s))) :: [(Double, String)] of
    [(d, "")] -> Just d
    _ -> case reads (T.unpack (stripUnit (T.strip s))) :: [(Integer, String)] of
      [(i, "")] -> Just (fromIntegral i)
      _ -> Nothing
  _ -> Nothing
  where
    stripUnit s = fromMaybe s (T.stripSuffix "pt" s <|> T.stripSuffix "px" s)

alignAttr :: [NodeAttribute] -> Maybe Align
alignAttr as = case attr "align" as of
  Just (JString "left") -> Just AlignLeft
  Just (JString "center") -> Just AlignCenter
  Just (JString "right") -> Just AlignRight
  _ -> Nothing

imageBlock :: Ctx -> [NodeAttribute] -> Block
imageBlock ctx as =
  Image
    { imgIndent = ctxIndent ctx
    , imgSrc = maybe "" renderScalar (attr "src" as)
    , imgWidth = lengthAttr "width" as
    , imgHeight = lengthAttr "height" as
    , imgAlign = fromMaybe AlignLeft (alignAttr as)
    , imgAlt = maybe "" renderScalar (attr "alt" as)
    }

-- | A table's rows. @tr@ children (directly, or in @thead@, @tbody@ or
-- @tfoot@; fragments are looked through) are rows, and the @td@\/@th@
-- children of a row its cells. The rows of a @thead@ are the header; with
-- no @thead@, the leading rows made only of @th@ cells are. A @caption@,
-- and any other content, is laid out as blocks above the table.
tableBlocks :: Ctx -> [Node] -> [Block]
tableBlocks ctx cs =
  let (above, rows) = foldr part ([], []) (concatMap flatten cs)
      explicitHead = [r | (True, r) <- rows]
      (heads, body)
        | not (null explicitHead) = (explicitHead, [r | (False, r) <- rows])
        | otherwise = span (\r -> not (null r) && all fst r) (map snd rows)
      strip = map (map snd)
   in spaced 0 4 above ++ [Table (ctxIndent ctx) (strip heads) (strip body)]
  where
    flatten (NFragment xs _) = concatMap flatten xs
    flatten n = [n]
    part n (above, rows) = case n of
      NElement "tr" _ _ tcs _ -> (above, (False, rowCells tcs) : rows)
      NElement sec _ _ scs _
        | sec `elem` ["thead", "tbody", "tfoot"] ->
            (above, [(sec == "thead", rowCells tcs) | NElement "tr" _ _ tcs _ <- concatMap flatten scs] ++ rows)
      NElement "caption" _ val ccs _ -> (containerBlocks ctx (withValue val ccs) ++ above, rows)
      _ -> (containerBlocks ctx [n] ++ above, rows)
    rowCells tcs = [cell c | c <- concatMap flatten tcs, not (blankText c)]
    blankText = \case
      NText v _ -> T.all (`elem` [' ', '\t', '\r', '\n']) (renderScalar v)
      _ -> False
    plain = Ctx (ctxStyle ctx) 0 False
    cell = \case
      NElement t as val ccs _
        | t `elem` ["td", "th"] ->
            let isTh = t == "th"
                cctx = if isTh then plain {ctxStyle = Style Bold (styleSize (ctxStyle ctx))} else plain
                kids = withValue val ccs
             in (isTh, Cell (alignAttr as <|> numeric kids) (cellText cctx kids))
      other -> (False, Cell Nothing (cellText plain [other]))
    numeric = \case
      [NText (JInt _) _] -> Just AlignRight
      [NText (JFloat _) _] -> Just AlignRight
      _ -> Nothing

-- | A cell's content as one run list: its paragraphs joined by line breaks.
-- Rules are dropped, an image shows its alt text and a nested table its
-- cells' text, one row per line.
cellText :: Ctx -> [Node] -> [Inline]
cellText ctx = intercalate [Inline (ctxStyle ctx) "\n"] . filter (not . null) . concatMap blockRuns . containerBlocks ctx
  where
    blockRuns = \case
      Para {paraMarker = mk, paraRuns = rs} -> [maybe rs (\(Inline st t) -> Inline st (t <> " ") : rs) mk]
      Rule _ -> []
      Image {imgAlt = alt} -> [[Inline (ctxStyle ctx) alt] | not (T.null alt)]
      Table {tblHead = h, tblBody = b} ->
        [intercalate [Inline (ctxStyle ctx) " "] (map cellRuns r) | r <- h ++ b]

-- | An element with a value slot and no children shows that value as its
-- text, as @tramaj-react@ does; one with both keeps its children.
withValue :: Json -> [Node] -> [Node]
withValue JNull cs = cs
withValue v [] = [NText v Map.empty]
withValue _ cs = cs

inlineCtx :: Text -> Ctx -> Ctx
inlineCtx tag ctx = ctx {ctxStyle = restyle (ctxStyle ctx)}
  where
    restyle st@(Style face size) = case tag of
      t | t `elem` ["strong", "b"] -> Style (bolder face) size
      t | t `elem` ["em", "i", "cite", "var"] -> Style (italic face) size
      t | t `elem` ["code", "kbd", "samp"] -> Style (if face `elem` [Bold, BoldItalic, MonoBold] then MonoBold else Mono) size
      t | t `elem` ["small", "sub", "sup"] -> Style face (max 6 (size - 2))
      _ -> st
    bolder = \case
      Regular -> Bold
      Italic -> BoldItalic
      Mono -> MonoBold
      f -> f
    italic = \case
      Regular -> Italic
      Bold -> BoldItalic
      f -> f

elementBlocks :: Ctx -> Text -> [Node] -> [Block]
elementBlocks ctx tag cs = case tag of
  "hr" -> [Rule (ctxIndent ctx)]
  "p" -> spaced 0 6 (containerBlocks ctx cs)
  "pre" -> spaced 0 6 (containerBlocks ctx {ctxStyle = Style Mono 10, ctxPre = True} cs)
  "blockquote" -> spaced 0 6 (containerBlocks ctx {ctxIndent = ctxIndent ctx + listIndent, ctxStyle = italicOf (ctxStyle ctx)} cs)
  "ul" -> spaced 0 6 (listItems ctx (const "\x2022") cs)
  "ol" -> spaced 0 6 (listItems ctx (\i -> T.pack (show (i :: Int)) <> ".") cs)
  "li" -> item ctx {ctxIndent = ctxIndent ctx + listIndent} "\x2022" cs
  _ | Just size <- lookup tag headingSizes ->
        let s = fromIntegral size
         in spaced (s * 0.6) (s * 0.3) (containerBlocks ctx {ctxStyle = Style Bold size} cs)
  _ -> containerBlocks ctx cs
  where
    italicOf (Style f s) = Style (if f == Bold then BoldItalic else if f == Regular then Italic else f) s

headingSizes :: [(Text, Int)]
headingSizes = [("h1", 22), ("h2", 18), ("h3", 15), ("h4", 13), ("h5", 12), ("h6", 11)]

-- | The children of @ul@\/@ol@. Each @li@ child is an item with the next
-- marker; anything else in the list (text, a nested list not wrapped in a
-- @li@) is laid out at the list's indent without a marker. Fragments are
-- looked through, so a list built with @map@ numbers its items in order.
listItems :: Ctx -> (Int -> Text) -> [Node] -> [Block]
listItems ctx marker = go 1 . concatMap flatten
  where
    inner = ctx {ctxIndent = ctxIndent ctx + listIndent}
    flatten (NFragment cs _) = concatMap flatten cs
    flatten n = [n]
    go _ [] = []
    go i (NElement "li" _ val cs _ : rest) = item inner (marker i) (withValue val cs) ++ go (i + 1) rest
    go i (n : rest) = containerBlocks inner [n] ++ go i rest

-- | A list item: its blocks, with the marker on the first line of the first
-- one (or on an empty line of its own when the item opens with a rule).
item :: Ctx -> Text -> [Node] -> [Block]
item ctx marker cs = case containerBlocks ctx cs of
  p@Para {} : rest -> p {paraMarker = Just m} : rest
  bs -> emptyPara {paraMarker = Just m} : bs
  where
    m = Inline (ctxStyle ctx) marker
    emptyPara = Para (ctxIndent ctx) 0 0 Nothing False []

-- | Space above the first block and below the last.
spaced :: Double -> Double -> [Block] -> [Block]
spaced before after bs = case bs of
  [] -> []
  _ -> onLast (onFirst bs)
  where
    onFirst (p@Para {} : rest) = p {paraBefore = max before (paraBefore p)} : rest
    onFirst other = other
    onLast xs = case reverse xs of
      (p@Para {} : rest) -> reverse (p {paraAfter = max after (paraAfter p)} : rest)
      _ -> xs

-- | Lays out a sequence of sibling nodes: consecutive inline pieces become
-- one paragraph, block pieces stand as they are.
containerBlocks :: Ctx -> [Node] -> [Block]
containerBlocks ctx = flush . foldl' step ([], []) . concatMap (pieces ctx)
  where
    step (done, pending) = \case
      PInline r -> (done, r : pending)
      PBlocks bs -> (reverse bs ++ paraOf pending ++ done, [])
    flush (done, pending) = reverse (paraOf pending ++ done)
    paraOf [] = []
    paraOf rs
      | not (ctxPre ctx) && all blank rs = []
      | otherwise = [Para (ctxIndent ctx) 0 0 Nothing (ctxPre ctx) (reverse rs)]
    blank (Inline _ t) = T.all (`elem` [' ', '\t', '\r']) t

-- | How a value in text position becomes characters: a string is itself,
-- @null@ is nothing, a boolean is @true@\/@false@, an integer is its digits
-- and a float always has a fraction or an exponent (@3.0@), as @str@ writes
-- them. Anything structured is compact JSON.
renderScalar :: Json -> Text
renderScalar = \case
  JString s -> s
  JNull -> ""
  JBool b -> if b then "true" else "false"
  JInt i -> formatInteger i
  JFloat d -> formatFloat d
  other -> stringify other

-- Pages ----------------------------------------------------------------------

-- | Font metrics, supplied by the backend.
data Metrics = Metrics
  { textWidth :: Style -> Text -> Double
  -- ^ advance width of a run, in points
  , encodable :: Style -> Char -> Bool
  -- ^ whether the face can show the character; others are replaced by
  -- 'replaceUnencodable' before measuring
  , imageSize :: Text -> Maybe (Int, Int)
  -- ^ the pixel width and height of a loaded image, by its @src@; an image
  -- with none is laid out as its alt text (or @[image: src]@)
  }

-- | Page size and margins, in points.
data PageSpec = PageSpec
  { pageWidth :: Double
  , pageHeight :: Double
  , pageMargin :: Double
  }
  deriving stock (Eq, Show)

-- | A4 portrait with 2 cm margins.
a4 :: PageSpec
a4 = PageSpec 595.28 841.89 56.69

-- | Something drawn on a page, at absolute coordinates with the origin at
-- the bottom left, as PDF has it. Text is placed by its baseline's start.
data Placed
  = PlacedText Style Double Double Text
  | PlacedRule Double Double Double
  -- ^ from x, to x, at y
  | PlacedHLine Double Double Double Double Double
  -- ^ a table rule: line width, gray level (0 black, 1 white), from x, to
  -- x, at y
  | PlacedImage Text Double Double Double Double
  -- ^ an image by its @src@: x, y of its bottom left corner, width, height
  deriving stock (Eq, Show)

-- | The substitute for a character the font cannot show: U+FFFD
-- REPLACEMENT CHARACTER when the face has it (Noto Sans does), else @?@
-- (the standard 14 fonts). Either way the gap is visible on the page.
replacementChar :: Metrics -> Style -> Char
replacementChar m st = if encodable m st '\xFFFD' then '\xFFFD' else '?'

-- | Replaces each character the face cannot show with 'replacementChar'.
replaceUnencodable :: Metrics -> Style -> Text -> Text
replaceUnencodable m st = T.map (\c -> if c == '\n' || encodable m st c then c else r)
  where
    r = replacementChar m st

-- | The characters these blocks show that their face has no glyph for
-- (each drawn as 'replacementChar'), by face, sorted and without repeats.
-- An image's alt text counts only when the image has no size, as that is
-- when it is shown.
missingGlyphs :: Metrics -> [Block] -> [(Face, Char)]
missingGlyphs m = Set.toList . Set.fromList . concatMap block
  where
    block = \case
      Para {..} -> concatMap inline (maybe id (:) paraMarker paraRuns)
      Rule _ -> []
      Image {..}
        | Just (pw, ph) <- imageSize m imgSrc, pw > 0, ph > 0 -> []
        | otherwise -> inline (Inline (Style Italic 11) (if T.null imgAlt then "[image: " <> imgSrc <> "]" else imgAlt))
      Table {..} -> concatMap (concatMap inline . cellRuns) (concat (tblHead ++ tblBody))
    inline (Inline st t) = [(styleFace st, c) | c <- T.unpack t, c /= '\n', not (encodable m st c)]

lineHeight :: Style -> Double
lineHeight st = 1.25 * fromIntegral (styleSize st)

data Cursor = Cursor {curPages :: [[Placed]], curPage :: [Placed], curY :: Double, curFresh :: Bool}

-- | Breaks blocks into lines and lines into pages. Always at least one page,
-- possibly empty.
layoutPages :: Metrics -> PageSpec -> [Block] -> [[Placed]]
layoutPages m spec blocks = finish (foldl' block start blocks)
  where
    top = pageHeight spec - pageMargin spec
    bottom = pageMargin spec
    left = pageMargin spec
    right = pageWidth spec - pageMargin spec
    start = Cursor [] [] top True
    finish c = reverse (reverse (curPage c) : curPages c)

    newPage c = c {curPages = reverse (curPage c) : curPages c, curPage = [], curY = top, curFresh = True}
    -- Moves down by h, starting a new page first if h does not fit.
    room h c = if curY c - h < bottom && not (curFresh c) then newPage c else c
    skip h c = if curFresh c then c else c {curY = curY c - h}
    put ps c = c {curPage = reverse ps ++ curPage c, curFresh = False}

    block c = \case
      Image {..}
        | Just (pw, ph) <- imageSize m imgSrc, pw > 0, ph > 0 ->
            let avail = right - (left + imgIndent)
                aspect = fromIntegral ph / fromIntegral pw
                (w0, h0) = case (imgWidth, imgHeight) of
                  (Just w, Just h) -> (w, h)
                  (Just w, Nothing) -> (w, w * aspect)
                  (Nothing, Just h) -> (h / aspect, h)
                  (Nothing, Nothing) -> let w = min avail (fromIntegral pw) in (w, w * aspect)
                -- Shrink, keeping the proportions, to the text width and
                -- the page height.
                k = minimum [1, avail / w0, (top - bottom) / h0]
                (w, h) = (w0 * k, h0 * k)
                x = left + imgIndent + case imgAlign of
                  AlignLeft -> 0
                  AlignCenter -> (avail - w) / 2
                  AlignRight -> avail - w
                c' = room h (skip 4 c)
                y = curY c' - h
             in skip 6 ((put [PlacedImage imgSrc x y w h] c') {curY = y})
        | otherwise ->
            let alt = if T.null imgAlt then "[image: " <> imgSrc <> "]" else imgAlt
             in block c (Para imgIndent 0 6 Nothing False [Inline (Style Italic 11) alt])
      Table {..} -> table c tblIndent tblHead tblBody
      Rule indent ->
        let c' = room 12 (skip 0 c)
            y = curY c' - 6
         in (put [PlacedRule (left + indent) right y] c') {curY = y - 6}
      p@Para {} ->
        let x0 = left + paraIndent p
            ls = breakLines m (paraPre p) (right - x0) [Inline st (replaceUnencodable m st t) | Inline st t <- paraRuns p]
            -- An empty paragraph that carries a marker still takes one line.
            ls' = if null ls && isJust (paraMarker p) then [Line [] (lineHeight (markerStyle p))] else ls
            c1 = skip (paraBefore p) c
            c2 = foldl' (placeLine x0) c1 (zip [0 :: Int ..] ls')
         in if null ls' then c1 else skip (paraAfter p) c2
        where
          markerStyle q = maybe bodyStyle (\(Inline st _) -> st) (paraMarker q)
          placeLine x0 c (i, Line frags h) =
            let c' = room h c
                baseline = curY c' - 0.8 * h
                marker = case paraMarker p of
                  Just (Inline st t) | i == 0 ->
                    let t' = replaceUnencodable m st t
                     in [PlacedText st (x0 - textWidth m st t' - 4) baseline t']
                  _ -> []
                texts = [PlacedText st (x0 + dx) baseline t | (st, dx, t) <- frags]
             in (put (marker ++ texts) c') {curY = curY c' - h}

    -- Tables ---------------------------------------------------------------
    table c0 indent heads body
      | ncols == 0 = c0
      | otherwise = skip 6 (closeTable (foldl' row (begin (skip 4 c0)) (zip [0 :: Int ..] bodyL)))
      where
        x0 = left + indent
        ncols = maximum (0 : map length (heads ++ body))
        pad r = take ncols (r ++ repeat (Cell Nothing []))
        -- A header cell with no alignment of its own takes its column's.
        colAlign = case body of
          r : _ -> map cellAlign (pad r)
          [] -> replicate ncols Nothing
        headAligned = [zipWith (\cl a -> cl {cellAlign = cellAlign cl <|> a}) (pad r) colAlign | r <- heads]
        widths = columnWidths m (right - x0) (headAligned ++ map pad body)
        xs = scanl (+) x0 widths
        tableRight = last xs
        headL = map layRow headAligned
        bodyL = map (layRow . pad) body
        headH = sum (map fst headL)

        layRow cells =
          let cls = [ (cl, breakLines m False (w - 2 * cellPadX) [Inline st (replaceUnencodable m st t) | Inline st t <- cellRuns cl])
                    | (cl, w) <- zip cells widths ]
              h = maximum (lineHeight bodyStyle : [sum [lh | Line _ lh <- ls] | (_, ls) <- cls])
           in (h + 2 * cellPadY, cls)

        heavy y = PlacedHLine 0.8 0 x0 tableRight y
        light y = PlacedHLine 0.4 0.75 x0 tableRight y

        -- The top rule and the header rows, at the cursor.
        header c =
          let c1 = put [heavy (curY c)] c
              c2 = foldl' (\cc r -> placeRow cc r) c1 headL
           in if null headL then c1 else put [heavy (curY c2)] c2
        -- Keeps the header with the first body row.
        begin c =
          let firstH = case bodyL of
                (h, _) : _ -> h
                [] -> 0
           in header (room (headH + firstH) c)
        row c (i, r@(h, _))
          -- A row that does not fit goes to the next page, under the
          -- header again. ('begin' made room for the first one.)
          | i > 0 && curY c - h < bottom = placeRow (header (newPage (closeTable c))) r
          | otherwise = placeRow (if i > 0 then put [light (curY c)] c else c) r
        closeTable c = put [heavy (curY c)] c

        placeRow c (h, cls) =
          let topY = curY c
              cellsP =
                concat
                  [ placeCell cx w cl ls (topY - cellPadY)
                  | ((cl, ls), (cx, w)) <- zip cls (zip xs widths)
                  ]
           in (put cellsP c) {curY = topY - h}
        placeCell cx w cl ls y0 =
          let go _ [] = []
              go y (Line frags lh : rest) =
                let ext = lineExtent m frags
                    dx = case fromMaybe AlignLeft (cellAlign cl) of
                      AlignLeft -> cellPadX
                      AlignCenter -> (w - ext) / 2
                      AlignRight -> w - cellPadX - ext
                    baseline = y - 0.8 * lh
                 in [PlacedText st (cx + dx + fx) baseline t | (st, fx, t) <- frags] ++ go (y - lh) rest
           in go y0 ls

-- | Space between a cell's text and its column's edges.
cellPadX, cellPadY :: Double
cellPadX = 5
cellPadY = 3

-- | How far a laid-out line reaches from its left edge.
lineExtent :: Metrics -> [(Style, Double, Text)] -> Double
lineExtent m frags = case reverse frags of
  (st, x, t) : _ -> x + textWidth m st t
  [] -> 0

-- | Column widths, padding included, for rows of cells within @avail@
-- points. A column is as wide as its widest unbroken line when the whole
-- table fits that way. Otherwise each column gets its longest word, and the
-- room left over is shared in proportion to how much more each would need;
-- if even the longest words do not fit, they are scaled down to fit (and
-- words are cut by character).
columnWidths :: Metrics -> Double -> [[Cell]] -> [Double]
columnWidths m avail rows = map (+ 2 * cellPadX) inner
  where
    room = max 0 (avail - 2 * cellPadX * fromIntegral (length cols))
    cols = transpose [map runsOf r | r <- rows]
    runsOf cl = [Inline st (replaceUnencodable m st t) | Inline st t <- cellRuns cl]
    natural rs = maximum (0 : [lineExtent m frags | Line frags _ <- breakLines m False (1 / 0) rs])
    longestWord rs = maximum (0 : [textWidth m st t | TWord st t <- tokens False rs])
    maxW = [maximum (0 : map natural c) | c <- cols]
    minW = [maximum (0 : map longestWord c) | c <- cols]
    sumMax = sum maxW
    sumMin = sum minW
    inner
      | sumMax <= room = maxW
      | sumMin <= room =
          let extra = room - sumMin
              want = sumMax - sumMin
           in zipWith (\lo hi -> lo + extra * (hi - lo) / want) minW maxW
      | otherwise = [w * room / sumMin | w <- minW]

-- A laid-out line: fragments at x offsets from the paragraph's left edge,
-- and the line's height.
data Line = Line [(Style, Double, Text)] Double

-- One unit of line breaking.
data Tok = TWord Style Text | TSpace Style | TBreak Style

tokens :: Bool -> [Inline] -> [Tok]
tokens pre = concatMap tok
  where
    tok (Inline st t) = intercalate [TBreak st] (map (line st) (T.splitOn "\n" t))
    -- Preformatted text keeps a line whole; otherwise a line is words and
    -- spaces, and a run of whitespace is one space.
    line st l
      | pre = [TWord st l]
      | otherwise = [if T.head g == ' ' then TSpace st else TWord st g | g <- T.groupBy sameKind (T.map tab l)]
    tab c = if c == '\t' || c == '\r' then ' ' else c
    sameKind a b = (a == ' ') == (b == ' ')

-- | Greedy line breaking within @avail@ points.
breakLines :: Metrics -> Bool -> Double -> [Inline] -> [Line]
breakLines m pre avail runs = done (foldl' step (St [] [] 0 Nothing Nothing) (tokens pre runs))
  where
    w = textWidth m
    step s = \case
      TBreak st -> endLine (s {stLast = Just (fromMaybe st (stLast s))})
      TSpace st -> if null (stCur s) then s else s {stSpace = Just st}
      TWord st t
        | fits s st t -> addWord s st t
        | not (null (stCur s)) -> step (endLine s) (TWord st t)
        | otherwise -> splitLong s st t
    spaceW s = maybe 0 (\st -> w st " ") (stSpace s)
    fits s st t = stX s + spaceW s + w st t <= avail
    addWord s st t =
      let s' = case stSpace s of
            Just sp -> s {stCur = (sp, stX s, " ") : stCur s, stX = stX s + w sp " "}
            Nothing -> s
       in s' {stCur = (st, stX s', t) : stCur s', stX = stX s' + w st t, stSpace = Nothing, stLast = Just st}
    -- A word wider than a whole line is cut by character.
    splitLong s st t =
      let n = max 1 (length (takeWhile (\k -> w st (T.take k t) <= avail) [1 .. T.length t]))
          (h, rest) = T.splitAt n t
          s' = addWord s {stSpace = Nothing} st h
       in if T.null rest then s' else step (endLine s') (TWord st rest)
    endLine s =
      let frags = merge (reverse (stCur s))
          h = case [lineHeight st | (st, _, _) <- frags] of
            [] -> lineHeight (fromMaybe bodyStyle (stLast s))
            hs -> maximum hs
       in s {stLines = Line frags h : stLines s, stCur = [], stX = 0, stSpace = Nothing}
    done s
      | null (stCur s) = reverse (stLines s)
      | otherwise = reverse (stLines (endLine s))
    -- Adjacent fragments in one style are drawn as one run.
    merge = \case
      (a@(sa, xa, ta) : b@(sb, _, tb) : rest)
        | sa == sb -> merge ((sa, xa, ta <> tb) : rest)
        | otherwise -> a : merge (b : rest)
      xs -> xs

data St = St
  { stLines :: [Line]
  , stCur :: [(Style, Double, Text)]
  , stX :: Double
  , stSpace :: Maybe Style
  , stLast :: Maybe Style
  }
