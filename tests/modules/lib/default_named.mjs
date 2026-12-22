export default function named() { return 'before'; } export { named }; named = () => 'after';
