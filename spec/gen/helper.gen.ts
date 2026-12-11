// Sinh `vectors/helper.json` bằng cách GỌI HelperService THẬT của client. Đây là hợp đồng: bản native phải ra đúng từng giá trị.
// Chạy: scripts/vectors.sh (TZ=UTC). Vector là dữ liệu — sửa/thêm ca ở bảng CASES rồi chạy lại, đừng sửa tay vectors/*.json.
import { HelperService } from '../../../client/src/core/services/HelperService';
import { it } from 'vitest';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

// Hàm gọi lại có tên: JSON không chứa hàm, nên ca ghi {"$fn":"tên"}; hai phía native cài cùng bảng này.
const FN: Record<string, (...a: any[]) => any> = {
    ident: (v: any) => v,
    double: (v: any) => v * 2,
    inc: (v: any) => v + 1,
    isEven: (v: any) => v % 2 === 0,
    isPos: (v: any) => v > 0,
    nonEmpty: (v: any) => v !== '' && v != null,
    concat: (c: any, v: any) => String(c) + String(v),
    add: (c: any, v: any) => c + v,
    kv: (v: any, k: any) => `${k}:${v}`,
    cmpAsc: (a: any, b: any) => (a > b ? 1 : a < b ? -1 : 0),
    cmpDesc: (a: any, b: any) => (a < b ? 1 : a > b ? -1 : 0),
    gt2: (v: any) => v > 2,
    strlenDiff: (a: any, b: any) => String(a).length - String(b).length,
};

const U = ' '; // khoảng trắng không ngắt
const CASES: Record<string, any[][]> = {
    // ── kiểu ──
    isset: [[], [1], [null], [0, '', false], [1, null], ['a', 'b']],
    empty: [[null], [0], ['0'], [''], [false], [[]], [{}], ['a'], [1], [[0]], [{ a: 1 }], [' '], [0.0], ['00']],
    is_null: [[null], [0], [''], [false]],
    is_array: [[[]], [[1]], [{}], ['a'], [null]],
    is_string: [['a'], [''], [1], [null]],
    is_numeric: [[1], [1.5], ['1'], ['1.5'], [' 1 '], [''], ['abc'], ['1e3'], ['0x1A'], [null], [true], [[]], ['-5'], ['.5']],
    is_object: [[{}], [{ a: 1 }], [[]], [null], ['a']],
    is_bool: [[true], [false], [0], ['true']],
    is_int: [[1], [1.0], [1.5], ['1'], [0], [-3]],
    is_float: [[1.5], [1], [0.1], ['1.5']],
    count: [[null], ['abc'], ['😀'], [[1, 2, 3]], [{ a: 1, b: 2 }], [5], [true], [false], [[]], [{}]],
    sizeof: [[[1, 2]], [{ a: 1 }]],
    // ── chuỗi ──
    strlen: [['abc'], [''], [null], ['Việt Nam'], ['😀'], [12345], [true]],
    substr: [['abcdef', 1], ['abcdef', 1, 3], ['abcdef', -2], ['abcdef', -3, 2], ['abcdef', 2, -1], ['abcdef', 10], ['abcdef', 0, 0], ['Việt Nam', 2, 4], [null, 0, 2], ['abcdef', -10, 2], ['abcdef', 1, -10]],
    mb_substr: [['Việt Nam', 0, 4], ['abc', 1]],
    trim: [['  a b  '], ['xxaxx', 'x'], ['\n\ta\r\n'], [null], ['-a-', '-'], ['[a]', '[]'], ['a.b.', '.'], ['' + U + 'a' + U]],
    ltrim: [['  a '], ['00123', '0'], ['xxa', 'x']],
    rtrim: [['  a '], ['a,,', ','], ['1.500', '0']],
    strtolower: [['ABC Đ'], [''], [null], ['İ']],
    strtoupper: [['abc đ'], ['ß'], ['việt']],
    ucfirst: [['abc'], [''], ['élan'], [null], ['a b']],
    lcfirst: [['ABC'], [''], ['Éa']],
    ucwords: [['hello world'], ['hello-world foo', '-'], ['a  b'], ['hello\tworld\nfoo'], [''], ['việt nam']],
    str_replace: [['a', 'b', 'banana'], [['a', 'n'], ['1', '2'], 'banana'], [['a', 'n'], 'x', 'banana'], ['', 'x', 'abc'], ['a', '', 'aaa'], [['a'], ['b', 'c'], 'aaa'], ['aa', 'a', 'aaaa'], [['a', 'b'], ['b', 'c'], 'ab']],
    str_ireplace: [['A', 'x', 'banana'], [['A', 'N'], ['1', '2'], 'banana'], ['.', '!', 'a.b'], [['a', 'b'], ['x'], 'aabb']],
    explode: [[',', 'a,b,c'], [',', ''], ['', 'abc'], [',', 'a,b,c', 2], [',', 'a,b,c', -1], [',', 'a,b,c', 1], [',', 'a,b,c', 5], [', ', 'a, b'], [',', null], [',', 'a,b,c', 0]],
    implode: [[',', ['a', 'b']], [',', []], [['a', 'b']], [',', [1, null, 2]], [',', null], ['-', [1.5, true]], [', ', [[1, 2], 'x']]],
    str_repeat: [['ab', 3], ['ab', 0], ['ab', -1], ['ab', 2.9], [null, 3]],
    str_pad: [['5', 3, '0', 0], ['5', 3, '0'], ['5', 3, '0', 2], ['abc', 2], ['a', 6, 'xy', 2], ['a', 6, 'xy', 1], ['a', 6, 'xy', 0], ['abc', 8, '12345', 2], [null, 3, '-'], ['a', 4]],
    str_contains: [['abc', 'b'], ['abc', ''], ['abc', 'x'], [null, 'a']],
    str_starts_with: [['abc', 'ab'], ['abc', ''], ['abc', 'bc']],
    str_ends_with: [['abc', 'bc'], ['abc', ''], ['abc', 'ab']],
    str_word_count: [['a b  c'], [' hello world '], [''], ['a b c', 1], ['', 1], ['one\ttwo\nthree', 2]],
    str_split: [['abcdef'], ['abcdef', 2], ['abcde', 2], [''], ['abc', 0], ['abc', 10]],
    substr_count: [['aaa', 'a'], ['abab', 'ab'], ['aaa', 'aa'], ['abc', ''], ['abcabc', 'a', 1], ['abcabc', 'a', 0, 3], ['abcabc', 'b', 2, 2]],
    substr_replace: [['Hello', 'J', 0, 1], ['Hello', 'p!', -1], ['Hello', 'X', 2, 0], ['Hello', 'X', 1, -1], ['abc', 'Z', 10], ['abc', 'Z', -10, 1], ['abc', 'Z', 1]],
    nl2br: [['a\nb'], ['a\r\nb'], ['a\rb'], ['a\nb', false], ['x'], [null]],
    wordwrap: [['The quick brown fox', 10], ['The quick brown fox', 10, '<br>'], ['A very long woooooooooooord.', 8, '\n', true], ['A very long woooooooooooord.', 8], [''], ['short', 20], ['a b c d e f', 3], ['one two', 3, '|']],
    chunk_split: [['abcdefg', 3, '-'], ['abc', 1], ['abc'], ['', 2, '|']],
    sprintf: [['%s is %d', 'age', 7], ['%05d', 42], ['%5.1f', 3.14159], ['%-5s|', 'ab'], ['%5s|', 'ab'], ['%%'], ['%x', 255], ['%X', 255], ['%b', 5], ['%o', 8], ['%c', 65], ['%e', 12345.678], ['%.2e', 12345.678], ['%s', null], ['%d', '12abc'], ['%d', 'abc'], ['%f', '1.5'], ['%s %s', 'a'], ['100%'], ['%+d', 5], ['%08.3f', 3.14159], ['%3d|', 5], ['%-3d|', 5], ['%.3s', 'abcdef'], ['%s', 1.5], ['%s', true], ['%d', -7.9], ['%u', 5]],
    mb_strtolower: [['ĐẠI']],
    mb_strtoupper: [['đại']],
    mb_strlen: [['Việt'], ['😀']],
    strpos: [['hello', 'l'], ['hello', 'l', 3], ['hello', 'z'], ['hello', ''], ['hello', 'h', 1], [null, 'a'], ['Việt Nam', 'N']],
    strrpos: [['hello', 'l'], ['hello', 'z'], ['hello', 'l', 2], ['hello', 'l', 0], ['a-b-c', '-']],
    stripos: [['Hello', 'L'], ['Hello', 'z'], ['Hello', 'l', 3]],
    str_getcsv: [['a,b,c'], ['a,"b,c",d'], ['a;b', ';'], [''], ['"a""b",c'], ['a,,c'], ["'a,b',c", ',', "'"]],
    // ── HTML / mã hoá ──
    htmlspecialchars: [['<a href="x">T&C\'s</a>'], ['&amp;', 0, 'UTF-8', false], ['&amp;'], [null], ['a & b'], ['&lt;b&gt;', 0, 'UTF-8', false]],
    htmlspecialchars_decode: [['&lt;p&gt; &amp;amp; &quot;x&quot; &#039;y&#039;'], ['&amp;lt;']],
    escapeHtml: [['<b>'], [5]],
    escString: [['<b>"'], [null], [0], [false], [{ a: 1 }]],
    strip_tags: [['<p>Hello <b>World</b></p>'], ['<p>Hello <b>World</b></p>', '<b>'], ['a < b'], ['<br/>x<img src="a">'], ['<script>x</script>y'], ['<p>a</p><b>b</b>', '<p><b>']],
    addslashes: [['O\'Re"il\\ly'], ['a\0b']],
    stripslashes: [['O\\\'Re\\"il\\\\ly'], ['a\\']],
    urlencode: [['a b&c=d/é'], [''], ['~-_.!*()'], ['Việt']],
    urldecode: [['a+b%26c'], ['%C3%A9'], ['a%20b']],
    rawurlencode: [['a b+c'], ['é']],
    rawurldecode: [['a%20b+c']],
    base64_encode: [['hello'], [''], ['Việt Nam'], ['a'], ['ab']],
    base64_decode: [['aGVsbG8='], [''], ['Vmnhu4d0IE5hbQ=='], ['YQ==']],
    // ── mảng ──
    array_merge: [[[1, 2], [3]], [[], []], [{ a: 1 }, { b: 2 }], [{ a: 1, b: 2 }, { b: 3 }], [[1], { a: 2 }], [{ a: 1 }, [5, 6]], [[1], [2], [3, 4]], [], [[1]], [{ a: 1 }, null]],
    array_keys: [[[5, 6, 7]], [{ a: 1, b: 2 }], [{ 2: 'x', 1: 'y', a: 'z' }], [null], [[]], ['abc']],
    array_values: [[[1, 2]], [{ a: 1, b: 2 }], [{ 2: 'x', 1: 'y', a: 'z' }], [null]],
    array_reverse: [[[1, 2, 3]], [[]], [{ a: 1 }], [null]],
    array_unique: [[[1, 2, 2, 3, 1]], [['a', 'b', 'a']], [[1, '1', 1.0]], [[]], [[null, null, 0]]],
    array_slice: [[[1, 2, 3, 4, 5], 1], [[1, 2, 3, 4, 5], 1, 2], [[1, 2, 3, 4, 5], -2], [[1, 2, 3, 4, 5], 1, -1], [[1, 2, 3], 5], [[1, 2, 3], -5, 2], [[1, 2, 3], 0, 0], [{ a: 1 }, 0], [[1, 2, 3], 1, -5]],
    array_map: [[{ $fn: 'double' }, [1, 2, 3]], [null, [1, 2]], [null, [1, 2], ['a', 'b']], [null, [1, 2, 3], ['a']], [{ $fn: 'kv' }, { a: 1, b: 2 }], [{ $fn: 'kv' }, ['x', 'y']], [{ $fn: 'inc' }, null], [{ $fn: 'inc' }, []], [null, { a: 1 }], [{ $fn: 'inc' }, 'abc']],
    array_filter: [[[0, 1, '', 'a', null, false, [], {}], null], [[1, 2, 3, 4], { $fn: 'isEven' }], [{ a: 1, b: 0, c: 2 }], [{ a: 1, b: 2, c: 3 }, { $fn: 'gt2' }], [null], [[]], [{ a: 'x', b: '' }, { $fn: 'nonEmpty' }], [[0, '0', 'a', NaN]]],
    array_reduce: [[[1, 2, 3], { $fn: 'add' }, 0], [[1, 2, 3], { $fn: 'add' }], [['a', 'b'], { $fn: 'concat' }, ''], [[], { $fn: 'add' }, 9], [null, { $fn: 'add' }, 7], [[], { $fn: 'add' }]],
    array_find: [[[1, 2, 3, 4], { $fn: 'gt2' }], [[1, 2], { $fn: 'gt2' }], [null, { $fn: 'gt2' }], [[0, 1], { $fn: 'isEven' }]],
    array_find_key: [[[1, 2, 3, 4], { $fn: 'gt2' }], [[1, 2], { $fn: 'gt2' }], [null, { $fn: 'gt2' }]],
    array_column: [[[{ id: 1, n: 'a' }, { id: 2, n: 'b' }], 'n'], [[{ id: 1, n: 'a' }, { id: 2, n: 'b' }], 'n', 'id'], [[{ id: 1, n: 'a' }, { id: 2 }], 'n'], [[{ id: 1, n: 'a' }, 5, null], 'n'], [[{ id: 1, n: 'a' }], 'n', 'zz'], [null, 'n'], [[{ id: 1, n: 'a' }, { n: 'b' }], 'n', 'id']],
    array_combine: [[['a', 'b'], [1, 2]], [['a', 'b'], [1]], [[1, 2], ['x', 'y']], [[], []], [null, [1]], [['a', 'a'], [1, 2]], [[1, 2, 3], [4, 5, 6]]],
    array_chunk: [[[1, 2, 3, 4, 5], 2], [[1, 2], 5], [[], 2], [[1, 2], 0], [[1, 2, 3], 1], [null, 2]],
    array_pad: [[[1, 2], 5, 0], [[1, 2], -5, 0], [[1, 2, 3], 2, 0], [[], 2, 'x'], [null, 2, 0]],
    array_flip: [[['a', 'b']], [{ x: 'a', y: 'b' }], [[1, 1]], [null], [['a', 'b', 'a']]],
    array_sum: [[[1, 2, 3]], [[1.5, '2', 'x', null]], [[]], [null], [[true, 1]]],
    array_product: [[[2, 3, 4]], [[]], [[2, 'x']], [[2, '3']], [null]],
    array_count_values: [[['a', 'b', 'a', 1, '1']], [[]], [null], [[1, 1, 2]]],
    array_fill: [[0, 3, 'x'], [5, 2, 0], [0, 0, 1]],
    array_fill_keys: [[['a', 'b'], 0], [[1, 2], 'x'], [[], 1]],
    array_intersect: [[[1, 2, 3], [2, 3, 4]], [[1, 2, 3], [2, 3, 4], [3]], [[1, 2], []], [[1, 2, 2], [2]], [[1, '2'], ['1', 2]], [null, [1]]],
    array_diff: [[[1, 2, 3], [2]], [[1, 2, 3], [2], [3]], [['a', 'b'], []], [[1, 2, 3], [4]], [null, [1]], [[1, 2], [1, 2]]],
    array_intersect_key: [[{ a: 1, b: 2, c: 3 }, { a: 0, c: 0 }], [{ a: 1 }, { b: 2 }], [{ a: 1, b: 2 }, { a: 1 }, { b: 1 }], [{ a: 1, b: 2 }, { a: 9, b: 9 }]],
    array_diff_key: [[{ a: 1, b: 2, c: 3 }, { a: 0 }], [{ a: 1 }, { b: 2 }], [{ a: 1, b: 2 }, { a: 1 }, { b: 1 }]],
    array_search: [[2, [1, 2, 3]], [9, [1, 2, 3]], ['2', [1, 2, 3]], ['2', [1, 2, 3], true], [0, ['a', 'b']], [null, [0, null]], ['a', null], [true, [0, 1]], ['', [0, 1]], [1, ['1']]],
    in_array: [[2, [1, 2]], ['2', [1, 2]], ['2', [1, 2], true], [0, ['a']], [null, [0]], [1, null], [null, []], [true, [1]], [false, [0]], ['abc', [0]], ['1e1', ['10']], [null, ['']], [1, [[1]]]],
    array_key_exists: [['a', { a: 1 }], ['b', { a: 1 }], [0, [5]], [1, [5]], [-1, [5]], ['0', [5]], ['a', null], [1, { 1: 'x' }], ['a', { a: null }], ['0', { 0: 'x' }]],
    ksort: [[{ b: 1, a: 2, c: 0 }], [{ 10: 'x', 9: 'y', a: 'z' }], [{ B: 1, a: 2, A: 3 }], [{}], [{ 'é': 1, e: 2, f: 3 }]],
    krsort: [[{ b: 1, a: 2, c: 0 }], [{ 1: 'x', 2: 'y' }]],
    uksort: [[{ bb: 1, a: 2, ccc: 3 }, { $fn: 'strlenDiff' }], [{ b: 1, a: 2 }, { $fn: 'cmpAsc' }], [{ b: 1, a: 2 }, { $fn: 'cmpDesc' }]],
    range: [[1, 5], [5, 1], [0, 10, 5], [10, 0, 5], ['a', 'e'], ['e', 'a'], ['a', 'e', 2], [1, 1], [0, 1, 0.25], [1, 5, -2], ['1', '3'], ['A', 'C'], [3, 'x'], [1, 10, 100]],
    head: [[[1, 2]], [[]], [null], [{ a: 1 }], [[0]], [[null, 1]]],
    last: [[[1, 2]], [[]], [null], [[0]]],
    // ── toán ──
    min: [[3, 1, 2], [[3, 1, 2]], [1], ['5', 2], [[]], [], [1, 'a'], [[1.5, 2]], [-1, -2], [null, 1], [true, 2]],
    max: [[3, 1, 2], [[3, 1, 2]], [[]], ['5', 2], [1, 'a'], [0.1, 0.2], [null, -1]],
    abs: [[-3], [3], [-0.5], [0], ['-4']],
    ceil: [[1.2], [-1.2], [2], [1e10 + 0.5], ['1.1']],
    floor: [[1.8], [-1.2], [2], ['1.9']],
    round: [[2.5], [-2.5], [1.005, 2], [1234.5678, 2], [1234.5678, -2], [0.5], [1.45, 1], [2.675, 2], [5.055, 2], [1.955, 2], [-1.5], [3.14159, 3], [15, -1]],
    sqrt: [[16], [2], [-1], [0]],
    pow: [[2, 10], [2, 0.5], [0, 0], [-8, 1 / 3], [2, -1], [10, 21]],
    log: [[Math.E], [8, 2], [100, 10], [0], [-1], [1]],
    log10: [[1000], [0.001], [0]],
    exp: [[0], [1], [-1]],
    fmod: [[10, 3], [-10, 3], [5.5, 2], [1, 0], [7, -3]],
    intdiv: [[7, 2], [-7, 2], [7, -2], [1, 3], [0, 5], [5, 0]],
    pi: [[]],
    // ── JSON / số ──
    json_encode: [[{ a: 1, b: [1, 2, { c: null }] }], ['héllo "x"'], [[1, 'a', true, null]], [{}], [[]], [1.5], [{ a: 1, b: { c: 2 } }, 128], [[1, [2]], 128], [null], [{ a: undefined }], [' '], ['a/b'], [{ 2: 'x', 1: 'y', a: 'z' }], [0.1 + 0.2], [1e21], [-0], ['\u0001\t\n'], [{ a: [] , b: {} }, 128], [NaN]],
    json_decode: [['{"a":1,"b":[1,2]}'], ['[1,2,3]'], ['"x"'], ['null'], ['invalid'], [''], [null], ['{"a":1}', false], ['1e3'], ['12345678901234567890'], ['{"b":1,"a":2}'], ['{"2":"x","1":"y","a":"z"}'], ['true'], [' [1] '], ['{"a":{"b":{"c":[]}}}'], ['"\\u00e9\\ud83d\\ude00"']],
    number_format: [[1234567.891], [1234567.891, 2], [1234567.891, 2, ',', '.'], [1234.5, 2, '.', ' '], [0.5], [1.5], [2.5], [-1234.567, 1], ['1234.5', 1], [null], ['abc'], [1234.5678, 3, ',', ''], [999.999, 2], [-0.4], [1000], [123, 2], [0, 2], [1e21], [0.125, 2], [1.005, 2], [12345.6789, 0, '', ' '], [-999.5], [1234567, 0, '.', '.']],
    formatNumber: [[1234.5], [1234.5, { decimals: 0 }], [1234.5, { decimals: 1, prefix: '$', suffix: ' USD' }], [1234.5, { thousandsSeparator: ' ', decimalSeparator: ',' }], [0]],
    // ── ngày giờ (TZ=UTC) ──
    date: [['Y-m-d H:i:s', 1], ['Y-m-d', 86400 * 365], ['D, d M Y', 1700000000], ['l jS \\o\\f F', 1700000000], ['N w t L', 1700000000], ['g:i A / h:i a / G', 1700000000], ['U', 1700000000], ['y n j', 1700000000], ['\\Y\\m', 1700000000], ['u', 1700000000], ['Y-m-d', 951782400], ['t', 951782400], ['L', 951782400], ['L', 4102444800], ['z W', 1700000000], ['e T P O', 1700000000], ['Y-m-d H:i', 1700000000.9]],
    strtotime: [['2024-03-15', 0], ['2024-03-15 10:20:30', 0], ['+1 day', 1700000000], ['-2 weeks', 1700000000], ['+1 month', 1700000000], ['+1 year', 1700000000], ['3 hours', 1700000000], ['next monday', 1700000000], ['last friday', 1700000000], ['tomorrow', 1700000000], ['yesterday', 1700000000], ['today', 1700000000], ['now', 1700000000], ['garbage', 1700000000], ['March 5, 2024', 0], ['2024-03-15T10:00:00Z', 0], ['2024-03-15T10:00:00+07:00', 0], ['15 March 2024', 0], ['+1 month', 1706659200]],
    mktime: [[10, 30, 15, 6, 20, 2024], [0, 0, 0, 1, 1, 1970], [23, 59, 59, 12, 31, 1999], [12, 0, 0, 13, 1, 2024], [0, 0, 0, 3, 0, 2024], [25, 61, 61, 1, 1, 2024]],
    formatDate: [['2024-03-05T07:08:09Z'], ['2024-03-05T07:08:09Z', 'DD/MM/YYYY HH:mm:ss'], ['2024-03-05T07:08:09Z', 'D/M/YY H:m:s'], [1700000000000, 'YYYY-MM-DD'], ['not a date'], ['2024-03-05', 'MMMM'], ['2024-03-05T07:08:09Z', 'YYYYMMDD'], [0, 'HH:mm']],
    diffInDays: [['2024-01-01', '2024-01-31'], ['2024-01-31', '2024-01-01'], ['2024-01-01T00:00:00Z', '2024-01-01T23:59:59Z']],
    diffInHours: [['2024-01-01T00:00:00Z', '2024-01-02T01:30:00Z']],
    diffInMinutes: [['2024-01-01T00:00:00Z', '2024-01-01T01:30:30Z']],
    diffInSeconds: [['2024-01-01T00:00:00Z', '2024-01-01T00:01:30.5Z'], [0, 5000]],
    // ── ép kiểu / tiện ích ──
    intval: [['42'], ['42abc'], ['abc'], [3.99], [-3.99], [null], [true], ['0x1A', 16], ['  7 '], ['1e3'], ['101', 2], [''], ['-0'], [[]], ['9007199254740993']],
    floatval: [['1.5abc'], ['abc'], [null], ['.5'], ['1e3'], [' 2.5 '], ['-'], [true]],
    strval: [[null], [1], [1.5], [true], [false], [[1, 2]], [{ a: 1 }], [1e21], [0.1 + 0.2], [-0], [100], [1e-7]],
    boolval: [[0], [''], ['0'], ['a'], [[]], [{}], [null], [NaN], [1], ['false']],
    gettype: [[null], [true], [1], [1.5], ['a'], [[]], [{}], [1.0]],
    slug: [['Xin chào Việt Nam!'], ['  Hello   World  '], ['a_b c'], ['Đường phố', '_'], ['--a--'], ['A & B'], [null], ['Ünïcödé'], ['x--y']],
    truncate: [['abcdefghij', 5], ['abc', 5], ['abcdefghij', 6, '…'], ['abcdefghij', 5, ''], ['abcdefghij', 2, '...'], [null], ['x'.repeat(120)]],
    deepClone: [[{ a: [1, { b: 2 }] }], [[1, 2]], ['x'], [null], [1]],
    data_get: [[{ a: { b: [10, 20] } }, 'a.b.1'], [{ a: { b: 1 } }, 'a.c', 'def'], [{ a: null }, 'a.b', 'def'], [{ a: 1 }, 'a'], [null, 'a', 'd'], [{ a: { b: 1 } }, 'a.b.c', 'd'], [{ a: false }, 'a', 'd'], [{ a: 0 }, 'a', 'd'], [[1, 2, 3], '1'], [{ a: 'str' }, 'a.length']],
    old: [['k'], ['k', 'dflt'], ['k', null]],
};

const norm = (v: any): any => {
    if (v === undefined) return { $undef: 1 };
    if (typeof v === 'number') {
        if (Number.isNaN(v)) return { $n: 'NaN' };
        if (v === Infinity) return { $n: 'Infinity' };
        if (v === -Infinity) return { $n: '-Infinity' };
        if (Object.is(v, -0)) return { $n: '-0' };
        return v;
    }
    if (Array.isArray(v)) return v.map(norm);
    if (v && typeof v === 'object') {
        if (v instanceof Date) return { $date: v.getTime() };
        // Thứ tự khoá của JS (số nguyên tăng dần rồi theo chèn) được giữ nguyên bằng mảng cặp để native so đúng thứ tự.
        return { $obj: Object.keys(v).map(k => [k, norm(v[k])]) };
    }
    return v;
};
// Đầu vào: mọi object thành {"$obj": [[k,v]…]} để giữ thứ tự chèn mà JSON object của Swift/Kotlin có thể làm mất.
const encodeIn = (v: any): any => {
    if (typeof v === 'number') return norm(v);
    if (Array.isArray(v)) return v.map(encodeIn);
    if (v && typeof v === 'object') {
        if ('$fn' in v) return v;
        return { $obj: Object.keys(v).map(k => [k, encodeIn(v[k])]) };
    }
    return v;
};
const decodeIn = (v: any): any => {
    if (Array.isArray(v)) return v.map(decodeIn);
    if (v && typeof v === 'object') {
        if ('$fn' in v) return FN[v.$fn];
        if ('$undef' in v) return undefined;
        if ('$n' in v) return v.$n === 'NaN' ? NaN : v.$n === 'Infinity' ? Infinity : v.$n === '-Infinity' ? -Infinity : -0;
        if ('$obj' in v) return Object.fromEntries(v.$obj.map(([k, x]: any) => [k, decodeIn(x)]));
    }
    return v;
};

it('helper vectors', () => {
    const h: any = new HelperService();
    const out: any[] = [];
    for (const [fn, cases] of Object.entries(CASES)) {
        for (const args of cases) {
            if (typeof h[fn] !== 'function') throw new Error(`HelperService không có ${fn}`);
            const input = args.map(a => JSON.parse(JSON.stringify(encodeIn(a), (_k, x) => (x === undefined ? { $undef: 1 } : x))));
            let result: any;
            try { result = { out: norm(h[fn](...args.map(a => decodeIn(JSON.parse(JSON.stringify(encodeIn(a))))))) }; }
            catch (e: any) { result = { throws: true }; }
            out.push({ fn, args: input, ...result });
        }
    }
    const file = resolve(process.cwd(), '../saola-native/spec/vectors/helper.json');
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, JSON.stringify({ tz: 'UTC', fns: Object.keys(FN), vectors: out }, null, 0).replace(/\},\{"fn"/g, '},\n{"fn"') + '\n');
    console.log(`${out.length} vectors, ${Object.keys(CASES).length} hàm`);
});
