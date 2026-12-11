// Sinh `vectors/i18n.json` bằng cách GỌI TranslationService và HelperService THẬT của client.
// Chạy: scripts/vectors.sh. Vector là dữ liệu — sửa/thêm ca ở đây rồi chạy lại, đừng sửa tay vectors/*.json.
import { TranslationService } from '../../../client/src/core/services/TranslationService';
import { HelperService } from '../../../client/src/core/services/HelperService';
import { it } from 'vitest';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

const CONFIG = {
    scope: 'web',
    locale: 'en',
    fallbackLocale: 'en',
    messages: {
        en: {
            json: {
                'Welcome': 'Welcome, :name!',
                'Hello :Name': 'Hi :NAME, :name, :Name',
                'Key with :id and :identifier': 'ID=:id, Full=:identifier',
                'NoRecurse': 'Hello :name!',
                'Fallback only': 'Only in EN',
                'Items': '{0} none|{1,2} a couple|[3,19] several|[20,*] many',
                'Apples': 'one apple|:count apples',
                'OnlyNegative': '[*,0] non-positive|[1,*] positive',
            },
            groups: {
                auth: {
                    failed: 'These credentials do not match our records.',
                    throttle: 'Too many login attempts. Please try again in :seconds seconds.',
                },
                messages: {
                    errors: {
                        required: 'The :attribute field is required.',
                    },
                },
                'pkg::group': {
                    item: 'Package item :name',
                },
                a: {
                    x: 'From a',
                    b: {
                        y: 'From a.b nested',
                    },
                },
                'a.b': {
                    z: 'From a.b exact',
                },
            },
        },
        vi: {
            json: {
                'Welcome': 'Xin chào, :name!',
                'Apples': 'một quả|:count quả',
                'Items': '{0} không có|[1,5] vài mục|nhiều mục',
            },
            groups: {
                auth: {
                    failed: 'Thông tin đăng nhập không đúng.',
                },
            },
        },
    },
    catalogs: {
        en: {
            scope: 'web',
            revision: 1,
            messages: {
                nav: {
                    home: 'Home',
                    user: {
                        profile: 'Profile of :name',
                    },
                },
                onlyEn: 'EN catalog text',
            },
        },
        vi: {
            scope: 'web',
            revision: 2,
            messages: {
                nav: {
                    home: 'Trang chủ',
                    user: {
                        profile: 'Hồ sơ của :name',
                    },
                },
            },
        },
    },
};

it('i18n vectors', () => {
    const vectors: any[] = [];

    const runCase = (name: string, fn: (t: TranslationService, h: HelperService) => any) => {
        const t = new TranslationService();
        t.init(JSON.parse(JSON.stringify(CONFIG)));
        const h = new HelperService();
        h.initTranslations(JSON.parse(JSON.stringify(CONFIG)));
        try {
            const out = fn(t, h);
            vectors.push({ name, out });
        } catch (e: any) {
            vectors.push({ name, throws: true, message: String(e?.message || e) });
        }
    };

    // ── trans / __ / lang ──
    runCase('trans_json_interp', (t) => t.trans('Welcome', { name: 'an' }));
    runCase('trans_case_variants', (t) => t.trans('Hello :Name', { name: 'bình' }));
    runCase('trans_longest_key_first', (t) => t.trans('Key with :id and :identifier', { id: 7, identifier: 'ABC' }));
    runCase('trans_no_recursive_interp', (t) => t.trans('NoRecurse', { name: ':other', other: 'BAD' }));
    runCase('trans_numeric_bool_replace', (t) => t.trans('auth.throttle', { seconds: 30 }));
    runCase('trans_group_dot', (t) => t.trans('auth.failed'));
    runCase('trans_nested_group', (t) => t.trans('messages.errors.required', { attribute: 'email' }));
    runCase('trans_pkg_namespace', (t) => t.trans('pkg::group.item', { name: 'Saola' }));
    runCase('trans_longest_group_prefix', (t) => [t.trans('a.x'), t.trans('a.b.y'), t.trans('a.b.z')]);
    runCase('trans_locale_override_and_fallback', (t) => [
        t.trans('Welcome', { name: 'Minh' }, 'vi'),
        t.trans('Fallback only', {}, 'vi'),
        t.trans('missing.key', {}, 'vi'),
    ]);
    runCase('helper_trans_aliases', (_, h) => [
        h.__('Welcome', { name: 'An' }),
        h.trans('auth.failed'),
        h.lang('Welcome', { name: 'An' }, 'vi'),
    ]);

    // ── choice / trans_choice ──
    runCase('choice_exact_and_ranges_en', (t) => [
        t.choice('Items', 0),
        t.choice('Items', 1),
        t.choice('Items', 2),
        t.choice('Items', 5),
        t.choice('Items', 20),
        t.choice('Items', 100),
    ]);
    runCase('choice_negative_range', (t) => [
        t.choice('OnlyNegative', -3),
        t.choice('OnlyNegative', 0),
        t.choice('OnlyNegative', 1),
    ]);
    runCase('choice_plural_en', (t) => [
        t.choice('Apples', 0),
        t.choice('Apples', 1),
        t.choice('Apples', 2),
        t.choice('Apples', 5),
    ]);
    runCase('choice_plural_vi', (t) => [
        // Intl.PluralRules('vi') chỉ có 'other' → luôn chọn forms[0]!
        t.choice('Apples', 0, {}, 'vi'),
        t.choice('Apples', 1, {}, 'vi'),
        t.choice('Apples', 2, {}, 'vi'),
        t.choice('Items', 0, {}, 'vi'),
        t.choice('Items', 3, {}, 'vi'),
        t.choice('Items', 9, {}, 'vi'),
    ]);
    runCase('helper_choice_aliases', (_, h) => [
        h.choice('Apples', 3),
        h.trans_choice('Items', 2),
    ]);

    // ── text (catalog tree) ──
    runCase('text_catalog_lookup', (t) => [
        t.text('nav.home'),
        t.text('nav.user.profile', { name: 'Lan' }),
        t.text('nav.home', {}, null, 'vi'),
        t.text('onlyEn', {}, null, 'vi'),
        t.text('missing.path', {}, 'Default Value'),
        t.text('missing.path'),
    ]);
    runCase('helper_text_shorthand', (_, h) => [
        h.text('nav.home'),
        h.text('missing.key', 'Fallback label'),
        h.text('nav.user.profile', { name: 'Hoa' }),
        h.text('missing.key', { name: 'Hoa' }, 'Default :name'),
    ]);

    // ── catalog lifecycle / held / validation / setLocale ──
    runCase('held_format', (t) => {
        const initial = t.held();
        const empty = new TranslationService();
        empty.init({});
        return [initial, empty.held()];
    });
    runCase('install_upgrade_and_downgrade', (t) => {
        const down = t.install('vi', { scope: 'web', revision: 1, messages: { nav: { home: 'Old' } } });
        const same = t.install('vi', { scope: 'web', revision: 2, messages: { fresh: 'Mới' } });
        const up = t.install('en', { scope: 'web', revision: 5, messages: { nav: { home: 'Home v5' } } });
        return {
            down,
            same,
            up,
            viOldRemoved: t.text('nav.home', {}, 'GONE', 'vi'),
            viNew: t.text('fresh', {}, null, 'vi'),
            enNew: t.text('nav.home'),
            held: t.held(),
        };
    });
    runCase('refresh_replaces_and_updates_fallback', (t) => {
        t.refresh({
            scope: 'web',
            fallbackLocale: 'vi',
            catalogs: { vi: { scope: 'web', revision: 3, messages: { nav: { home: 'Trang chủ mới' } } } },
        });
        return { fallback: t.fallbackLocale, viHome: t.text('nav.home', {}, null, 'vi'), held: t.held() };
    });
    runCase('set_locale_behavior', (t) => {
        const same = t.setLocale('en');
        const changed = t.setLocale('vi');
        return { same, changed, locale: t.locale, welcome: t.trans('Welcome', { name: 'Tâm' }) };
    });

    // ── error cases ──
    runCase('err_scope_mismatch_install', (t) => t.install('en', { scope: 'admin', revision: 2, messages: {} }));
    runCase('err_scope_mismatch_refresh', (t) => t.refresh({ scope: 'admin', catalogs: {} }));
    runCase('err_invalid_revision_neg', (t) => t.install('en', { scope: 'web', revision: -1, messages: {} }));
    runCase('err_invalid_revision_float', (t) => t.install('en', { scope: 'web', revision: 1.5, messages: {} }));
    runCase('err_invalid_key_dot', (t) => t.install('en', { scope: 'web', revision: 2, messages: { 'a.b': 'x' } }));
    runCase('err_invalid_key_space', (t) => t.install('en', { scope: 'web', revision: 2, messages: { 'a b': 'x' } }));
    runCase('err_invalid_key_proto', (t) => t.install('en', { scope: 'web', revision: 2, messages: JSON.parse('{"__proto__":"x"}') }));
    runCase('err_invalid_key_constructor', (t) => t.install('en', { scope: 'web', revision: 2, messages: { constructor: 'x' } }));
    runCase('err_invalid_tree_array', (t) => t.install('en', { scope: 'web', revision: 2, messages: [] as any }));
    runCase('err_depth_exceeds_32', (t) => {
        let tree: any = 'leaf';
        for (let i = 0; i < 34; i++) tree = { k: tree };
        return t.install('en', { scope: 'web', revision: 2, messages: tree });
    });
    runCase('err_unloaded_locale', (t) => t.setLocale('fr'));

    const file = resolve(process.cwd(), '../saola-native/spec/vectors/i18n.json');
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, JSON.stringify({ config: CONFIG, vectors }, null, 2) + '\n');
    console.log(`${vectors.length} i18n vectors`);
});
