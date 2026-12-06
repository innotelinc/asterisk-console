/**
 * One mirror pass in its own process.
 *
 * The boot pass and a manual pass are two processes on one database file, which
 * is how "SQLite constraint failed" happened. platform-mirror.test.js runs two
 * of these against one /data database at the same instant.
 */
const { mirror } = await import('../../server/platform-link.js');

try {
  const result = await mirror();
  console.log(JSON.stringify(result));
} catch (error) {
  console.error(error.stack || error.message);
  process.exit(1);
}
