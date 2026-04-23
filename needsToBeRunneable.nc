#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <math.h>
#include <time.h>

#define MAX_THREADS 8

typedef struct {
    long start;
    long end;
} Range;

long *primes = NULL;
long prime_count = 0;
pthread_mutex_t mutex;

int is_prime(long n) {
    if (n < 2) return 0;
    if (n == 2) return 1;
    if (n % 2 == 0) return 0;
    for (long i = 3; i <= sqrt(n); i += 2) {
        if (n % i == 0)
            return 0;
    }
    return 1;
}

void *find_primes(void *arg) {
    Range *range = (Range *)arg;

    for (long i = range->start; i <= range->end; i++) {
        if (is_prime(i)) {
            pthread_mutex_lock(&mutex);

            primes = realloc(primes, (prime_count + 1) * sizeof(long));
            if (!primes) {
                perror("Memory allocation failed");
                exit(EXIT_FAILURE);
            }

            primes[prime_count++] = i;
            pthread_mutex_unlock(&mutex);
        }
    }

    free(range);
    return NULL;
}

int main(int argc, char *argv[]) {
    if (argc != 2) {
        printf("Usage: %s <max_number>\n", argv[0]);
        return EXIT_FAILURE;
    }

    long max = atol(argv[1]);
    pthread_t threads[MAX_THREADS];

    pthread_mutex_init(&mutex, NULL);

    long chunk = max / MAX_THREADS;
    clock_t start_time = clock();

    for (int i = 0; i < MAX_THREADS; i++) {
        Range *range = malloc(sizeof(Range));
        range->start = i * chunk + 1;
        range->end = (i == MAX_THREADS - 1) ? max : (i + 1) * chunk;

        if (pthread_create(&threads[i], NULL, find_primes, range) != 0) {
            perror("Thread creation failed");
            return EXIT_FAILURE;
        }
    }

    for (int i = 0; i < MAX_THREADS; i++) {
        pthread_join(threads[i], NULL);
    }

    clock_t end_time = clock();

    FILE *file = fopen("primes.txt", "w");
    if (!file) {
        perror("File open failed");
        return EXIT_FAILURE;
    }

    for (long i = 0; i < prime_count; i++) {
        fprintf(file, "%ld\n", primes[i]);
    }

    fclose(file);

    double time_spent = (double)(end_time - start_time) / CLOCKS_PER_SEC;

    printf("Found %ld prime numbers up to %ld\n", prime_count, max);
    printf("Execution time: %.4f seconds\n", time_spent);

    free(primes);
    pthread_mutex_destroy(&mutex);

    return EXIT_SUCCESS;
}