// Sinh vector đối chiếu từ client THẬT (không có globalSetup biên dịch của client). Chạy: `scripts/vectors.sh`.
export default {
    root: new URL('../../client', import.meta.url).pathname,
    test: {
        environment: 'jsdom',
        include: ['../saola-native/spec/gen/**/*.gen.ts'],
        globals: true,
    },
};
