/** The TELNO mark: a voice arc over a dot, drawn in currentColor. */
export function BrandMark({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" aria-hidden="true" focusable="false">
      <path
        d="M3.8 12.6a8.2 8.2 0 0 1 16.4 0"
        stroke="currentColor"
        strokeWidth="2.3"
        strokeLinecap="round"
      />
      <circle cx="12" cy="17.6" r="2.2" fill="currentColor" />
    </svg>
  );
}
