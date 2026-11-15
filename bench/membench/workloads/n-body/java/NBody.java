/* n-body — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Float protocol:
 * same operations, same order as the C reference.
 */
public class NBody {

    static final double PI = 3.141592653589793;
    static final double SOLAR_MASS = 4.0 * PI * PI;
    static final double DAYS_PER_YEAR = 365.24;

    static class Body {
        double x, y, z, vx, vy, vz, mass;
        Body(double x, double y, double z, double vx, double vy, double vz, double mass) {
            this.x = x; this.y = y; this.z = z;
            this.vx = vx; this.vy = vy; this.vz = vz;
            this.mass = mass;
        }
    }

    static Body[] init() {
        Body[] b = new Body[] {
            new Body(0, 0, 0, 0, 0, 0, SOLAR_MASS),
            new Body(4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01,
                     1.66007664274403694e-03, 7.69901118419740425e-03, -6.90460016972063023e-05,
                     9.54791938424326609e-04 * SOLAR_MASS),
            new Body(8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01,
                     -2.76742510726862411e-03, 4.99852801234917238e-03, 2.30417297573763929e-05,
                     2.85885980666130812e-04 * SOLAR_MASS),
            new Body(1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01,
                     2.96460137564761618e-03, 2.37847173959480950e-03, -2.96589568540237556e-05,
                     4.36624404335156298e-05 * SOLAR_MASS),
            new Body(1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01,
                     2.68067772490389322e-03, 1.62824170038242295e-03, -9.51592254519715870e-05,
                     5.15138902046611451e-05 * SOLAR_MASS),
        };
        for (int i = 1; i < 5; i++) {
            b[i].vx *= DAYS_PER_YEAR;
            b[i].vy *= DAYS_PER_YEAR;
            b[i].vz *= DAYS_PER_YEAR;
        }
        double px = 0.0, py = 0.0, pz = 0.0;
        for (int i = 0; i < 5; i++) {
            px += b[i].vx * b[i].mass;
            py += b[i].vy * b[i].mass;
            pz += b[i].vz * b[i].mass;
        }
        b[0].vx = -px / SOLAR_MASS;
        b[0].vy = -py / SOLAR_MASS;
        b[0].vz = -pz / SOLAR_MASS;
        return b;
    }

    static void advance(Body[] b, double dt) {
        for (int i = 0; i < 5; i++) {
            for (int j = i + 1; j < 5; j++) {
                double dx = b[i].x - b[j].x;
                double dy = b[i].y - b[j].y;
                double dz = b[i].z - b[j].z;
                double d2 = dx * dx + dy * dy + dz * dz;
                double mag = dt / (d2 * Math.sqrt(d2));
                b[i].vx -= (dx * b[j].mass) * mag;
                b[i].vy -= (dy * b[j].mass) * mag;
                b[i].vz -= (dz * b[j].mass) * mag;
                b[j].vx += (dx * b[i].mass) * mag;
                b[j].vy += (dy * b[i].mass) * mag;
                b[j].vz += (dz * b[i].mass) * mag;
            }
        }
        for (int i = 0; i < 5; i++) {
            b[i].x += dt * b[i].vx;
            b[i].y += dt * b[i].vy;
            b[i].z += dt * b[i].vz;
        }
    }

    static double energy(Body[] b) {
        double e = 0.0;
        for (int i = 0; i < 5; i++) {
            e += 0.5 * b[i].mass * (b[i].vx * b[i].vx + b[i].vy * b[i].vy + b[i].vz * b[i].vz);
            for (int j = i + 1; j < 5; j++) {
                double dx = b[i].x - b[j].x;
                double dy = b[i].y - b[j].y;
                double dz = b[i].z - b[j].z;
                e -= (b[i].mass * b[j].mass) / Math.sqrt(dx * dx + dy * dy + dz * dz);
            }
        }
        return e;
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1000;
        Body[] b = init();
        System.out.printf("%.9f%n", energy(b));
        for (int i = 0; i < n; i++) advance(b, 0.01);
        System.out.printf("%.9f%n", energy(b));
    }
}
